"""hub_profile.py check refuses a plan with bad values. Run: python3 -m unittest discover -s scripts/tests"""
from __future__ import annotations

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "scripts/hub_profile.py"
CASES = json.loads((Path(__file__).parent / "plan_bad_values.json").read_text())["cases"]
sys.path.insert(0, str(ROOT / "scripts"))
import plan_schema  # noqa: E402


class PlanCheckTests(unittest.TestCase):
    def setUp(self) -> None:
        self.folder = Path(tempfile.mkdtemp(prefix="hub-plan-check-"))
        self.addCleanup(shutil.rmtree, self.folder)
        shutil.copytree(ROOT / "template/profile", self.folder, dirs_exist_ok=True)
        self.plan = json.loads((self.folder / "plan/PersonalPlan.json").read_text())

    def check(self, plan: object) -> subprocess.CompletedProcess:
        (self.folder / "plan/PersonalPlan.json").write_text(json.dumps(plan))
        return subprocess.run([sys.executable, "-I", str(TOOL), "check", str(self.folder)],
                              capture_output=True, text=True)

    def assertRefused(self, plan: object, path: str) -> str:
        result = self.check(plan)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(f"error: plan/PersonalPlan.json: {path}: ", result.stdout)
        return result.stdout

    def test_the_clean_plan_passes(self) -> None:
        result = self.check(self.plan)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertNotIn("error:", result.stdout)

    def test_a_plan_with_every_field_passes(self) -> None:
        found = plan_schema.check_plan(plan_schema.example("PlanData"))
        self.assertEqual((found.errors, found.notes), ([], []))

    def test_each_bad_value_is_refused_and_named(self) -> None:
        self.assertEqual(len(CASES), 9)
        for case in CASES:
            with self.subTest(case["name"]):
                plan, failed = plan_schema.apply(self.plan, case["ops"])
                self.assertIsNone(failed, "the case does not fit the template plan")
                self.assertRefused(plan, case["path"])

    def test_a_typed_move_in_price_is_set_by_an_update_and_checked(self) -> None:
        pin = {"op": "test", "path": "/moveIn/items/0/id", "value": "sample-fridge"}
        plan, failed = plan_schema.apply(self.plan, [pin, {"op": "add", "path": "/moveIn/items/0/priceINR", "value": 29000}])
        self.assertIsNone(failed)
        self.assertEqual(self.check(plan).returncode, 0)
        plan, _ = plan_schema.apply(self.plan, [pin, {"op": "add", "path": "/moveIn/items/0/priceINR", "value": "29,000"}])
        self.assertRefused(plan, "moveIn.items[0].priceINR")

    def test_the_error_says_what_is_allowed_and_quotes_nothing(self) -> None:
        plan, _ = plan_schema.apply(self.plan, [
            {"op": "replace", "path": "/financeWorkspace/roadmap/events/1/direction", "value": "zarquon"}])
        output = self.assertRefused(plan, "financeWorkspace.roadmap.events[1].direction")
        self.assertIn('"inflow", "outflow"', output)
        self.assertNotIn("zarquon", output)

    def test_a_key_the_decoder_requires_is_refused_when_missing(self) -> None:
        # 27 Dec 2026: the template lacked this one, and decoding it in HubTests failed on it.
        del self.plan["inputs"]["registeredAgreement"]
        output = self.assertRefused(self.plan, "inputs.registeredAgreement")
        self.assertIn("is missing; it must be true or false", output)
        # A version 1 file is filled in as the app reads it.
        self.plan["schemaVersion"] = 1
        self.assertEqual(self.check(self.plan).returncode, 0)

    def test_the_sprint_keys_the_app_writes_are_checked(self) -> None:
        health = self.plan["healthWorkspace"]
        health["removedCheckpointIDs"], health["retiredCycleIDs"] = ["example-checkpoint"], ["example-cycle"]
        self.assertEqual(self.check(self.plan).returncode, 0)
        for key in ("removedCheckpointIDs", "retiredCycleIDs"):
            health[key] = "not a list"
            self.assertRefused(self.plan, f"healthWorkspace.{key}")
            health[key] = []

    def test_covers_is_accepted_and_its_shape_checked(self) -> None:
        event = self.plan["financeWorkspace"]["roadmap"]["events"][1]
        event["covers"] = [{"kind": "loanInterest", "sourceID": "sample-interest-dec"}]
        self.assertEqual(plan_schema.check_plan(self.plan).errors, [])
        self.assertEqual(plan_schema.check_plan(self.plan).notes, [])
        for wrong in ("tax", [{"kind": 1}], ["tax"]):
            event["covers"] = wrong
            self.assertEqual([path for path, _ in plan_schema.check_plan(self.plan).errors],
                             ["financeWorkspace.roadmap.events[1].covers"], wrong)

    def test_insurance_is_checked_as_the_app_checks_it(self) -> None:
        plan = plan_schema.example("PlanData")
        self.assertEqual(plan_schema.check_plan(plan).errors, [])
        cover, quote = plan["insurance"]["covers"][0], plan["insurance"]["quotes"][0]
        cover["coverAmount"], quote["yearlyPremium"] = 2e12, 2e12
        self.assertEqual({path for path, _ in plan_schema.check_plan(plan).errors},
                         {"insurance.covers[0].coverAmount", "insurance.quotes[0].yearlyPremium"})
        cover["coverAmount"], quote["yearlyPremium"] = 1e12, 1e12
        quote["chosen"] = True
        plan["insurance"]["quotes"].append({"id": "another", "coverID": quote["coverID"], "chosen": True})
        plan["insurance"]["quotes"].append({"id": "orphan", "coverID": "no-such-cover"})
        self.assertEqual({path for path, _ in plan_schema.check_plan(plan).errors},
                         {"insurance.quotes[1].chosen", "insurance.quotes[2].coverID"})

    def test_a_reference_to_nothing_is_refused(self) -> None:
        plan = plan_schema.example("PlanData")
        plan["decisionWorkspace"]["bankTerms"][0]["bankID"] = "no-such-bank"
        found = plan_schema.check_plan(plan)
        self.assertIn("decisionWorkspace.bankTerms[0].bankID", [path for path, _ in found.errors])

    def test_an_unknown_key_is_a_note_that_does_not_name_it(self) -> None:
        self.plan["zarquon"] = 1
        result = self.check(self.plan)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("note: plan/PersonalPlan.json: ", result.stdout)
        self.assertNotIn("zarquon", result.stdout)

    def test_an_update_that_would_make_the_plan_bad_is_refused(self) -> None:
        (self.folder / "plan/updates/bad.json").write_text(json.dumps({
            "id": "bad", "summary": "s", "ops": [{"op": "replace", "path": "/inputs/price", "value": -1}]}))
        result = self.check(self.plan)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("error: plan/updates/bad.json: applied to plan/PersonalPlan.json, inputs.price: ", result.stdout)

    def test_each_update_says_whether_the_plan_holds_it(self) -> None:
        self.assertIn("applies to plan/PersonalPlan.json", self.check(self.plan).stdout)
        self.plan["homeStatus"]["headline"] = "Changed on the Mac"
        result = self.check(self.plan)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("would be skipped against plan/PersonalPlan.json as written (operation 1", result.stdout)

    def test_a_file_under_another_name_is_pointed_out(self) -> None:
        (self.folder / "plan/personal-plan.json").write_text("{}")
        self.assertIn("note: plan/personal-plan.json: Hub does not read this file", self.check(self.plan).stdout)

    def test_a_build_json_the_generator_would_refuse_fails_the_check(self) -> None:
        (self.folder / "build.json").write_text(json.dumps({"team": "abcde12345"}))
        result = self.check(self.plan)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("error: build.json: team is not usable: an Apple team id is 10 upper-case", result.stdout)


if __name__ == "__main__":
    unittest.main()
