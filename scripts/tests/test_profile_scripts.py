#!/usr/bin/env python3
"""Tests for hub_profile.py and release_personal.sh. Run: python3 -m unittest discover -s scripts/tests

Everything is invented and lives in a temporary folder. The release script is run against a stand-in source
tree whose generator, and with stand-in xcodebuild and codesign, so nothing is built or signed.
"""
from __future__ import annotations

import contextlib
import errno
import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "scripts/hub_profile.py"
RELEASE = ROOT / "scripts/release_personal.sh"
TEMPLATE = ROOT / "template/profile"


class Scratch(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp(prefix="hub-profile-test-"))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.profile = self.tmp / "profile"

    def tool(self, *args: str) -> subprocess.CompletedProcess:
        return subprocess.run([sys.executable, "-I", str(TOOL), *args], capture_output=True, text=True)

    def write(self, path: str, content: str | bytes | dict, root: Path | None = None) -> Path:
        target = (root or self.profile) / path
        target.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(content, dict):
            content = json.dumps(content)
        target.write_bytes(content.encode() if isinstance(content, str) else content)
        return target


class InitTests(Scratch):
    def test_writes_the_template_and_it_passes_the_check(self) -> None:
        result = self.tool("init", str(self.profile))
        self.assertEqual(result.returncode, 0, result.stderr)
        for path in ("profile.json", "plan/PersonalPlan.json", "cards/CardsPersonal.json", "README.md"):
            self.assertTrue((self.profile / path).is_file(), path)
        check = self.tool("check", str(self.profile))
        self.assertEqual(check.returncode, 0, check.stdout)

    def test_never_writes_over_a_folder_that_holds_something(self) -> None:
        self.write("plan/PersonalPlan.json", "mine")
        result = self.tool("init", str(self.profile))
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.profile / "plan/PersonalPlan.json").read_text(), "mine")


class CheckTests(Scratch):
    def test_prints_names_and_counts_and_no_contents(self) -> None:
        shutil.copytree(TEMPLATE, self.profile)
        output = self.tool("check", str(self.profile)).stdout
        for expected in ("3 roadmap items", "cards: 2", "Sample loan letter.pdf", "2027-02-01-registration-booked.json"):
            self.assertIn(expected, output)
        for secret in ("Sample House", "Sampletown", "Everyday card", "hub.example.com", "EXAMPLE-DEPLOYMENT",
                       "400000", "5000000", "Registration is booked"):
            self.assertNotIn(secret, output)

    def test_every_part_is_optional_but_an_empty_folder_is_not_a_profile(self) -> None:
        self.write("cards/CardsPersonal.json", {"profiles": [{"id": "a", "productKey": "p", "nickname": "n"}]})
        self.assertEqual(self.tool("check", str(self.profile)).returncode, 0)
        shutil.rmtree(self.profile)
        self.profile.mkdir()
        self.assertEqual(self.tool("check", str(self.profile)).returncode, 1)

    def test_each_problem_is_named_and_nothing_from_the_file_is_quoted(self) -> None:
        shutil.copytree(TEMPLATE, self.profile)
        self.write("plan/PersonalPlan.json", "SECRETWORD {")
        self.write("cards/CardsPersonal.json", {"profiles": [{"id": "a", "last4": "SECRETWORD"}, {"id": "a"}]})
        self.write("documents/fake.pdf", "SECRETWORD")
        self.write("plan/updates/bad.json", {"id": "bad", "summary": "s", "ops": [{"op": "move", "path": "/a"}]})
        self.write("hub/connection.json", {"address": "http://SECRETWORD.example", "token": "SECRETWORD"})
        self.write("signing/dist.p12", "x")
        os.symlink(TEMPLATE / "resume/resume.pdf", self.profile / "documents/linked.pdf")
        result = self.tool("check", str(self.profile))
        self.assertEqual(result.returncode, 1)
        for path in ("plan/PersonalPlan.json", "cards/CardsPersonal.json", "documents/fake.pdf", "plan/updates/bad.json",
                     "hub/connection.json", "signing/dist.p12", "documents/linked.pdf"):
            self.assertIn(path, result.stdout)
        self.assertNotIn("SECRETWORD", result.stdout + result.stderr)

    def test_takes_both_plan_versions_and_refuses_a_newer_one(self) -> None:
        shutil.copytree(TEMPLATE, self.profile)
        plan = json.loads((self.profile / "plan/PersonalPlan.json").read_text())
        for version, status in ((1, 0), (2, 0), (3, 1)):
            plan["schemaVersion"] = version
            self.write("plan/PersonalPlan.json", plan)
            self.assertEqual(self.tool("check", str(self.profile)).returncode, status, version)

    def test_two_updates_may_not_share_an_id(self) -> None:
        shutil.copytree(TEMPLATE, self.profile)
        shutil.copy(self.profile / "plan/updates/2027-02-01-registration-booked.json", self.profile / "plan/updates/again.json")
        result = self.tool("check", str(self.profile))
        self.assertEqual(result.returncode, 1)
        self.assertIn("same id", result.stdout)

    def test_an_update_that_names_a_row_by_position_must_pin_it(self) -> None:
        # Since 3.9 a to-do, payment or question can be deleted in the app, which moves every later row up one.
        # An update that says "row 0" without checking which row that is would then change a different one.
        shutil.copytree(TEMPLATE, self.profile)
        plan = json.loads((self.profile / "plan/PersonalPlan.json").read_text())
        row = plan["tasks"][0]
        change = {"op": "replace", "path": "/tasks/0/notes", "value": "Sample note"}
        self.write("plan/updates/by-position.json", {"id": "by-position", "summary": "s", "ops": [
            {"op": "test", "path": "/homeStatus/headline", "value": plan["homeStatus"]["headline"]}, change]})
        result = self.tool("check", str(self.profile))
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("/tasks/0", result.stdout)
        self.assertIn("by position", result.stdout)
        self.write("plan/updates/by-position.json", {"id": "by-position", "summary": "s", "ops": [
            {"op": "test", "path": "/tasks/0/id", "value": row["id"]}, change]})
        self.assertEqual(self.tool("check", str(self.profile)).returncode, 0)

    def test_an_update_cannot_change_where_events_and_reminders_go(self) -> None:
        # The phone keeps its own (HubConnections.keepingDestinations), so such an update would do nothing.
        shutil.copytree(TEMPLATE, self.profile)
        changes = [("/hubConnections/calendarsLeftAlone", []), ("/hubConnections/eventCalendarName", "Example team"),
                   ("/hubConnections/reminderListByName", True), ("/hubConnections/eventsFollowPick", True),
                   ("/hubConnections", {"eventCalendarName": "Example team"}),
                   ("/hubConnections/reminderListID", "example-list"), ("/hubConnections/reminderListID", ""),
                   ("/hubConnections/eventCalendarID", "example-calendar"),
                   ("/hubConnections", {"eventCalendarID": "example-calendar"})]
        for path, value in changes:
            self.write("plan/updates/names.json",
                       {"id": "names", "summary": "s", "ops": [{"op": "add", "path": path, "value": value}]})
            result = self.tool("check", str(self.profile))
            self.assertEqual(result.returncode, 1, path)
            self.assertIn("cannot change", result.stdout, path)
        self.write("plan/updates/names.json", {"id": "names", "summary": "s", "ops": [
            {"op": "test", "path": "/hubConnections/eventCalendarName", "value": ""},
            {"op": "replace", "path": "/hubConnections/eventCalendarID", "value": ""}]})
        self.assertEqual(self.tool("check", str(self.profile)).returncode, 0)

    def test_a_plan_without_the_calendar_settings_is_noted_not_refused(self) -> None:
        shutil.copytree(TEMPLATE, self.profile)
        self.assertNotIn("Family", self.tool("check", str(self.profile)).stdout)
        plan = json.loads((self.profile / "plan/PersonalPlan.json").read_text())
        del plan["hubConnections"]
        self.write("plan/PersonalPlan.json", plan)
        result = self.tool("check", str(self.profile))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("note: plan/PersonalPlan.json", result.stdout)
        self.assertIn("Family", result.stdout)

    def test_an_update_the_plan_already_holds_is_not_applied_again(self) -> None:
        # A base plan read back from a phone lists the updates it took. A phone skips those ids, so the check
        # must too: applied a second time, an update that adds a to-do would make two with one id.
        shutil.copytree(TEMPLATE, self.profile)
        plan = json.loads((self.profile / "plan/PersonalPlan.json").read_text())
        task = dict(plan["tasks"][0])
        self.write("plan/updates/adds-a-to-do.json",
                   {"id": "adds-a-to-do", "summary": "s", "ops": [{"op": "add", "path": "/tasks/-", "value": task}]})
        result = self.tool("check", str(self.profile))
        self.assertEqual(result.returncode, 1, "applied to a plan that holds the to-do, the ids collide")
        plan["appliedPatches"] = [{"id": "adds-a-to-do", "result": "applied", "date": "2027-02-01"}]
        self.write("plan/PersonalPlan.json", plan)
        result = self.tool("check", str(self.profile))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("plan/updates/adds-a-to-do.json is already recorded in", result.stdout)

    def test_a_document_the_plan_names_but_the_folder_lacks_is_pointed_out(self) -> None:
        shutil.copytree(TEMPLATE, self.profile)
        (self.profile / "documents/Sample loan letter.pdf").unlink()
        result = self.tool("check", str(self.profile))
        self.assertEqual(result.returncode, 0)
        self.assertIn("note: the plan names Sample loan letter.pdf", result.stdout)

    def test_signing_files_that_are_not_there_yet_are_pointed_out(self) -> None:
        # The template's build.json names files it cannot ship; the release script is what insists on them.
        shutil.copytree(TEMPLATE, self.profile)
        self.write("build.json", {"bundleId": "org.example.hub", "signing": {"appProfile": "signing/app.mobileprovision"}})
        result = self.tool("check", str(self.profile))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("note: build.json: signing.appProfile", result.stdout)


@unittest.skipUnless(sys.platform == "darwin", "the release script signs with macOS tools")
class BuildSettingsTests(Scratch):
    """A newcomer's build.json: what passes the check must also sign and install."""

    def build(self, **filled) -> subprocess.CompletedProcess:
        if not self.profile.exists():
            shutil.copytree(TEMPLATE, self.profile)
        settings = json.loads((TEMPLATE / "build.json").read_text())
        settings.update(filled)
        self.write("build.json", settings)
        return self.tool("check", str(self.profile))

    def test_a_bundle_id_and_a_team_are_enough_and_the_sample_entitlements_are_pointed_out(self) -> None:
        result = self.build(bundleId="org.example.hub", team="ZZZZZ99999")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("signing.appEntitlements still holds the example", result.stdout)

    def test_placeholders_are_refused_with_what_to_write(self) -> None:
        for filled, words in (
            ({"team": "ZZZZZ99999"}, "write bundleId"),
            ({"bundleId": "com.example.hub", "team": "ZZZZZ99999"}, "com.yourname.hub"),
            ({"bundleId": "org.example.hub", "team": "ABCDE12345"}, "your own 10-character"),
            ({"bundleId": "org.example.hub", "team": "ZZZZZ99999",
              "widgetBundleId": "org.example.other"}, "org.example.hub.HubWidgets"),
            ({"signing": {"identity": "Apple Development: Example Person (ABCDE12345)"}}, "signing.identity is the example"),
        ):
            with self.subTest(filled):
                result = self.build(**filled)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn(words, result.stdout)

    def test_signing_with_the_sample_entitlements_is_refused(self) -> None:
        result = self.build(bundleId="org.example.hub", team="ZZZZZ99999",
                            signing={"identity": "Example Identity",
                                     "appEntitlements": "signing/app.entitlements.plist"})
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("signing.appEntitlements still holds the example", result.stdout)


class ProfilePartsTests(Scratch):
    """The parts an export adds: each is checked, and none has to be there."""

    def card(self) -> None:
        self.write("cards/CardsPersonal.json", {"profiles": [{"id": "a", "productKey": "p"}]})

    def test_a_cards_file_the_app_would_refuse_does_not_pass(self) -> None:
        row = {"id": "t", "cardId": "a", "date": "2027-01-01", "amountINR": 1}
        card = {"id": "a", "productKey": "p"}
        for profiles, transactions, words in (
            ([{"id": "a"}], [], "needs a productKey"),
            ([dict(card, id="no spaces allowed")], [], "its own id"),
            ([dict(card, statementDay=99)], [], "statementDay must be"),
            ([dict(card, dueOffsetDays=61)], [], "dueOffsetDays must be"),
            ([dict(card, last4=1234)], [], "written as text"),
            ([card], [row, row], "the same id"),
            ([card], [dict(row, date="nope")], "YYYY-MM-DD"),
            ([card], [{k: v for k, v in row.items() if k != "amountINR"}], "amountINR"),
        ):
            with self.subTest(words):
                shutil.rmtree(self.profile, True)
                self.write("cards/CardsPersonal.json", {"profiles": profiles, "transactions": transactions})
                result = self.tool("check", str(self.profile))
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn(words, result.stdout)

    def test_settings_photos_and_resume_copies_are_read(self) -> None:
        self.card()
        self.write("settings.json", {"name": "Meera", "hiddenAreas": ["health"]})
        self.write("photos/one.jpg", b"x")
        self.write("resume/index.json", {"mainID": "a1", "copies": [{"id": "a1", "hasTex": True}]})
        self.write("resume/versions/a1.tex", "tex")
        result = self.tool("check", str(self.profile))
        self.assertEqual(result.returncode, 0, result.stdout)
        for line in ("settings: yes", "repair photos: 1", "résumé copies: 1"):
            self.assertIn(line, result.stdout)
        self.assertNotIn("Meera", result.stdout)

    def test_a_wrong_value_is_refused_without_quoting_it(self) -> None:
        for path, content, words in (
            ("settings.json", {"name": 7}, "name must be"),
            ("settings.json", {"hiddenAreas": ["SECRETWORD"]}, "hiddenAreas must be"),
            ("photos/one.heic", b"x", "not a .jpg"),
            ("resume/index.json", {"mainID": "../x", "copies": [{"id": "../x"}]}, "plain ids"),
            ("resume/index.json", {"mainID": "a", "copies": [{"id": "a", "hasPDF": True}]}, "file is missing"),
            ("cards/CardsPersonal.json", {"profiles": [{"id": "a", "productKey": "p"}],
                                          "statements": [{"id": "s", "cardId": "SECRETWORD"}]}, "does not hold"),
            ("resume/index.json", {"mainID": "a", "copies": [{"id": "a", "fileName": "../SECRETWORD"}]}, "plain file name"),
            ("cards/CardsPersonal.json", {"profiles": [{"id": "a", "productKey": "p"}],
                                          "transactions": [{"id": "t", "cardId": "a", "date": "2027-01-01",
                                                            "amountINR": 1e30}]}, "too large"),
            ("cards/CardsPersonal.json", {"profiles": [], "statements": "SECRETWORD"}, "not a cards file"),
        ):
            with self.subTest(path=path, words=words):
                shutil.rmtree(self.profile, True)
                self.card()
                self.write(path, content)
                result = self.tool("check", str(self.profile))
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn(words, result.stdout)
                self.assertNotIn("SECRETWORD", result.stdout)


class LeftoverTests(Scratch):
    """`check` passes the untouched template; `leftovers` says what in a folder is still its invention."""

    def listed(self, *flags: str) -> list[str]:
        result = self.tool("leftovers", str(self.profile), *flags)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout.splitlines()

    def edit(self, path: str, change) -> None:
        data = json.loads((self.profile / path).read_text())
        change(data)
        self.write(path, data)

    def test_an_untouched_template_is_listed_file_by_file(self) -> None:
        shutil.copytree(TEMPLATE, self.profile)
        output = self.listed()
        for path in ("plan/PersonalPlan.json", "cards/CardsPersonal.json", "documents/Sample loan letter.pdf",
                     "resume/name.txt", "hub/connection.json"):
            self.assertIn(f"{path}: still the template's file {path}", output)
        for kept in ("README.md", "build.json", "signing/"):
            self.assertFalse([line for line in output if line.startswith(kept)], kept)

    def test_a_half_edited_folder_lists_each_value_that_is_still_invented(self) -> None:
        shutil.copytree(TEMPLATE, self.profile)
        self.edit("plan/PersonalPlan.json", lambda plan: plan["inputs"].update(price=6123456))
        self.edit("cards/CardsPersonal.json", lambda cards: cards["profiles"][0].update(nickname="Daily"))
        output = self.listed()
        for line in ('plan/PersonalPlan.json /inputs/requestedLoan: 3000000',
                     'plan/PersonalPlan.json /payments/0/grossAmount: 200000',
                     'plan/PersonalPlan.json /propertyName: "Sample House"',
                     'cards/CardsPersonal.json /profiles/0/creditLimitINR: 100000'):
            self.assertIn(line, output)
        self.assertNotIn("6123456", "\n".join(line for line in output if "/inputs/price" in line))
        for changed in ("plan/PersonalPlan.json /inputs/price", "cards/CardsPersonal.json /profiles/0/nickname"):
            self.assertFalse([line for line in output if line.startswith(changed + ":")], changed)

    def test_a_row_moved_and_a_paper_renamed_are_still_found(self) -> None:
        self.write("plan/PersonalPlan.json", {"payments": [
            {"id": "mine", "grossAmount": 123}, {"id": "other", "grossAmount": 200000}]})
        self.write("documents/My deed.pdf", (TEMPLATE / "documents/Sample loan letter.pdf").read_bytes())
        output = self.listed()
        self.assertIn("plan/PersonalPlan.json /payments/1/grossAmount: 200000", output)
        self.assertIn("documents/My deed.pdf: still the template's file documents/Sample loan letter.pdf", output)

    def test_what_hub_itself_writes_is_not_the_templates(self) -> None:
        self.write("plan/PersonalPlan.json", {
            "schemaVersion": 2, "mapURL": "https://maps.apple.com/", "healthWorkspace": {"durationDays": 100},
            "financeWorkspace": {"repayment": {"incrementAllocationPercent": 100, "jobSwitchDelayMonths": 0}},
            "payments": [{"id": "p", "tdsWithheld": 0}]})
        self.write("profile.json", {"format": "hub-profile", "version": 1, "updated": "2027-03-01"})
        note, *rest = self.listed()
        self.assertEqual(rest, ["nothing is still the template's"])
        self.assertIn("zeros, yes/no values", note)

    def test_a_choice_that_matches_is_listed_to_be_confirmed(self) -> None:
        self.write("plan/PersonalPlan.json", {"financeWorkspace": {"taxYear": {"regime": "new"}}})
        self.assertIn('plan/PersonalPlan.json /financeWorkspace/taxYear/regime: "new" (a choice: confirm)',
                      self.listed())

    def test_names_only_prints_no_value(self) -> None:
        self.write("plan/PersonalPlan.json", {"inputs": {"price": 5000000},
                                              "financeWorkspace": {"taxYear": {"regime": "new"}}})
        for flags in (("--names-only",), ()):
            output = "\n".join(self.listed(*flags))
            self.assertIn("plan/PersonalPlan.json /inputs/price", output)
            self.assertEqual("5000000" in output, not flags)
            self.assertEqual('"new"' in output, not flags)
        self.assertNotEqual(self.tool("check", str(self.profile), "--names-only").returncode, 0)

    def test_an_edited_copy_of_a_text_file_is_still_found_by_its_lines(self) -> None:
        resume = (TEMPLATE / "resume/resume.tex").read_text()
        self.write("resume/resume.tex", "% SECRETWORD\n" + resume)
        update = json.loads((TEMPLATE / "plan/updates/2027-02-01-registration-booked.json").read_text())
        update["ops"] = update["ops"][:2]
        update["id"], update["summary"] = "mine", "SECRETWORD"
        self.write("plan/updates/mine.json", json.dumps(update, indent=1))
        output = self.listed()
        lines = [n for n, line in enumerate(resume.splitlines(), 2) if "Sample" in line or "invented" in line]
        self.assertIn("resume/resume.tex: words of the template's on line(s) " + ", ".join(map(str, lines)), output)
        self.assertTrue([line for line in output if line.startswith("plan/updates/mine.json: words")], output)
        self.assertNotIn("SECRETWORD", "\n".join(output))
        self.assertNotIn("Company", "\n".join(output))

    def test_an_edited_value_that_still_says_sample_is_named_and_not_quoted(self) -> None:
        self.write("plan/PersonalPlan.json", {"propertyName": "Sample House SECRETWORD"})
        output = self.listed()
        self.assertIn("plan/PersonalPlan.json /propertyName: holds a word of the template's", output)
        self.assertNotIn("SECRETWORD", "\n".join(output))

    def test_prints_nothing_of_a_folder_that_shares_no_value(self) -> None:
        self.write("plan/PersonalPlan.json", {"propertyName": "SECRETWORD", "inputs": {"price": 7654321}})
        self.write("notes.json", "SECRETWORD {")
        output = "\n".join(self.listed())
        self.assertNotIn("SECRETWORD", output)
        self.assertNotIn("7654321", output)


class CloudTests(Scratch):
    """A file iCloud has evicted is reported and passed over; only a real fault fails the check."""

    def check_with(self, broken: str, number: int) -> tuple[int, str]:
        """Runs the check in-process with every read of `broken` failing as the system would."""
        spec = importlib.util.spec_from_file_location("hub_profile", TOOL)
        tool = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(tool)
        real = Path.open

        def stub(path: Path, *args, **kwargs):
            if path.name == broken:
                raise OSError(number, os.strerror(number))
            return real(path, *args, **kwargs)

        out = io.StringIO()
        with mock.patch.object(Path, "open", stub), contextlib.redirect_stdout(out):
            code = tool.check(self.profile)
        return code, out.getvalue()

    def test_an_evicted_file_is_not_checked_and_is_not_a_fault(self) -> None:
        for name, path, summary in (("PersonalPlan.json", "plan/PersonalPlan.json", "plan: not checked"),
                                    ("CardsPersonal.json", "cards/CardsPersonal.json", "cards: not checked"),
                                    ("connection.json", "hub/connection.json", "hub: not checked"),
                                    ("Sample loan letter.pdf", "documents/Sample loan letter.pdf", "documents: 2"),
                                    ("name.txt", "resume/name.txt", "résumé: 4"),
                                    ("profile.json", "profile.json", "")):
            with self.subTest(path):
                shutil.rmtree(self.profile, True)
                shutil.copytree(TEMPLATE, self.profile)
                code, output = self.check_with(name, errno.EDEADLK)
                self.assertEqual(code, 0, output)
                self.assertIn(f"note: {path}: still in iCloud, not checked", output)
                self.assertIn(summary, output)
                self.assertIn("ok, 1 still in iCloud and not checked", output)

    def test_any_other_read_failure_is_a_fault(self) -> None:
        shutil.copytree(TEMPLATE, self.profile)
        code, output = self.check_with("CardsPersonal.json", errno.EACCES)
        self.assertEqual(code, 1, output)
        self.assertIn("error: cards/CardsPersonal.json: could not be read", output)

    def test_placeholders_alone_are_still_a_profile_and_not_a_fault(self) -> None:
        self.write("plan/.PersonalPlan.json.icloud", "")
        self.write("documents/.Example.pdf.icloud", "")
        result = self.tool("check", str(self.profile))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        for path in ("plan/PersonalPlan.json", "documents/Example.pdf"):
            self.assertIn(f"note: {path}: still in iCloud, not checked", result.stdout)

    def test_an_evicted_document_the_plan_names_is_not_called_missing(self) -> None:
        shutil.copytree(TEMPLATE, self.profile)
        (self.profile / "documents/Sample loan letter.pdf").unlink()
        self.write("documents/.Sample loan letter.pdf.icloud", "")
        self.write("cards/CardsPersonal.json", "not json")
        result = self.tool("check", str(self.profile))
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertNotIn("does not hold", result.stdout)
        self.assertIn("1 problem(s)", result.stdout)


class ReleaseTests(Scratch):
    """The release script against a stand-in tree: it must generate with the profile, sign what build.json
    names, refuse an app that did not take the profile's identity, and leave no copy of the data behind."""

    def setUp(self) -> None:
        super().setUp()
        self.source = self.tmp / "source"
        self.out = self.tmp / "out"
        self.log = self.tmp / "calls.log"
        (self.source / "scripts").mkdir(parents=True)
        for name in ("hub_profile.py", "plan_schema.py", "hub_identity.py"):
            shutil.copy(TOOL.parent / name, self.source / "scripts" / name)
        shutil.copytree(TEMPLATE, self.source / "template/profile")
        # As the real generator does: the public project first, then the one that carries the profile.
        self.write("scripts/generate_project.py", """import pathlib, sys
with open(%r, 'a') as log: log.write('generate ' + ' '.join(sys.argv[1:]) + '\\n')
for name in ('App', 'App-local'):
    schemes = pathlib.Path(name + '.xcodeproj/xcshareddata/xcschemes')
    schemes.mkdir(parents=True)
    (schemes / 'App.xcscheme').write_text('x')
    print('Generated ' + name + '.xcodeproj with 1 app sources')
""" % str(self.log), root=self.source)
        shutil.copytree(TEMPLATE, self.profile)
        self.tools = self.tmp / "bin"
        self.stub("xcodebuild", """
echo "xcodebuild $*" >> "$CALLS"
while [ $# -gt 0 ]; do [ "$1" = -derivedDataPath ] && derived="$2"; shift; done
app="$derived/Build/Products/Release-iphoneos/App.app"
mkdir -p "$app/PlugIns/Widgets.appex"
printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string><key>CFBundleVersion</key><string>7</string></dict></plist>' "$BUILT_ID" > "$app/Info.plist"
""")
        self.stub("codesign", 'echo "codesign $*" >> "$CALLS"\n')
        for name in ("app.mobileprovision", "widget.mobileprovision", "app.plist", "widget.plist"):
            self.write("signing/" + name, name)
        self.build_json()

    def build_json(self, **change) -> None:
        settings = {"bundleId": "org.example.hub", "team": "ZZZZZ99999", "widget": True,
                    "device": {"udid": "UDID-EXAMPLE"},
                    "signing": {"identity": "Example Identity", "appProfile": "signing/app.mobileprovision",
                                "widgetProfile": "signing/widget.mobileprovision",
                                "appEntitlements": "signing/app.plist", "widgetEntitlements": "signing/widget.plist"}}
        settings.update(change)
        self.write("build.json", settings)

    def stub(self, name: str, body: str) -> None:
        path = self.write(name, "#!/bin/sh\n" + body, root=self.tools)
        path.chmod(0o755)

    def release(self, built_id: str = "org.example.hub", out: Path | None = None) -> subprocess.CompletedProcess:
        temporary = self.tmp / "tmp"
        temporary.mkdir(exist_ok=True)
        env = dict(os.environ, PATH=f"{self.tools}:{os.environ['PATH']}", CALLS=str(self.log), BUILT_ID=built_id,
                   HUB_SRC=str(self.source), TMPDIR=str(temporary))
        return subprocess.run(["bash", str(RELEASE), "--profile", str(self.profile), "--out", str(out or self.out)],
                              capture_output=True, text=True, env=env)

    def calls(self) -> str:
        return self.log.read_text() if self.log.exists() else ""

    def test_builds_signs_and_keeps_the_app(self) -> None:
        result = self.release()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        calls = self.calls()
        self.assertIn(f"generate --profile {self.profile.resolve()}", calls)
        self.assertIn("App-local.xcodeproj -scheme App -configuration Release", calls)
        app = self.out / "Hub-build7.app"
        self.assertEqual((app / "embedded.mobileprovision").read_text(), "app.mobileprovision")
        self.assertEqual((app / "PlugIns/Widgets.appex/embedded.mobileprovision").read_text(), "widget.mobileprovision")
        signed = [line for line in calls.splitlines() if line.startswith("codesign --force")]
        self.assertEqual(len(signed), 2)
        self.assertIn("Widgets.appex", signed[0])  # inside first, or signing the app would be undone
        self.assertIn("--sign Example Identity", signed[1])
        self.assertIn("signing/app.plist", signed[1])
        self.assertIn("UDID-EXAMPLE", result.stdout)
        self.assertEqual(os.listdir(self.tmp / "tmp"), [], "the copy of the tree, with its data, is removed")

    def test_refuses_an_app_that_did_not_take_the_profile(self) -> None:
        result = self.release(built_id="io.github.example.default")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("codesign", self.calls())
        self.assertFalse((self.out / "Hub-build7.app").exists())
        self.assertEqual(os.listdir(self.tmp / "tmp"), [])

    def test_a_team_without_the_widget_key_means_a_widget_to_sign(self) -> None:
        settings = json.loads((self.profile / "build.json").read_text())
        del settings["widget"]
        settings["team"] = "ZZZZZ99999"
        self.write("build.json", settings)
        self.assertEqual(self.release().returncode, 0)
        self.assertIn("Widgets.appex", self.calls())

    def test_refuses_an_extension_build_json_does_not_cover(self) -> None:
        self.build_json(widget=False)
        result = self.release()
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("codesign", self.calls())

    def test_stops_before_building_when_something_is_missing(self) -> None:
        (self.profile / "signing/widget.mobileprovision").unlink()
        result = self.release()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.calls(), "")

    def test_never_writes_the_app_into_the_tree_or_the_profile(self) -> None:
        for out in (self.source / "builds", self.profile / "builds"):
            result = self.release(out=out)
            self.assertNotEqual(result.returncode, 0, str(out))
        self.assertEqual(self.calls(), "")


if __name__ == "__main__":
    unittest.main()
