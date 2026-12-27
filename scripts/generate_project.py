#!/usr/bin/env python3
"""Generate the dependency-free Xcode project from local source files.

Run from any directory: python3 scripts/generate_project.py

Hub.xcodeproj, the tracked project, is always the public one: bundle id io.github.ayush5harma.hub, no
Apple team, no Keychain group and no widget target. A private identity writes a second project beside it,
Hub-local.xcodeproj (git-ignored), and leaves the tracked one public. The identity comes from, in order:

  --profile <dir>   <dir>/build.json; template/profile/build.json shows every field. The profile's own files are
                    bundled too: plan/PersonalPlan.json, cards/CardsPersonal.json, documents/*.pdf, media/* and
                    resume/ (copied to .hub-local/, git-ignored, under the names the app reads).
  Hub.local.json    at the repository root (git-ignored), in the same format. Identity only.

--personal, kept for one release, bundles instead the files staged in this checkout: PersonalPlan.json,
CardsPersonal.json and PropertyPlan.jpg in Hub/Resources and the files in PersonalDocuments/. It takes
its identity from Hub.local.json.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
from pathlib import Path
from typing import NamedTuple

parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
source_of_files = parser.add_mutually_exclusive_group()
source_of_files.add_argument("--profile", metavar="DIR", help="your Hub profile folder (build.json and your files)")
source_of_files.add_argument("--personal", action="store_true",
                             help="bundle the seed files staged in this checkout; needs Hub.local.json")
args = parser.parse_args()

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "Hub"
TESTS = ROOT / "HubTests"
UI_TESTS = ROOT / "HubUITests"
SHARED = ROOT / "Shared"
# Masked PDFs staged for --personal; ignored by git apart from its README.
PERSONAL_DOCUMENTS = ROOT / "PersonalDocuments"
WIDGETS = ROOT / "HubWidgets"
TARGETS = ("Hub", "HubWidgets", "HubTests", "HubUITests")
# Where a profile's files are copied, so the local project can name them.
STAGE = ROOT / ".hub-local/resources"
# Core files the widget compiles as its own, so the app and the widget count days the same way.
WIDGET_CORE_SOURCES = [ROOT / "Core/Sources/HubCore/HubCalendar.swift"]

PUBLIC_BUNDLE_ID = "io.github.ayush5harma.hub"
FIELDS = ("bundleId", "widgetBundleId", "team", "dataFolder", "keychainServicePrefix", "appKeychainGroup",
          "sharedKeychainGroup", "widget", "signing", "device", "features")
BUNDLE_ID = r"[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+"
KEYCHAIN_GROUP = r"[A-Z0-9]{10}\.[A-Za-z0-9.-]+"


class Identity(NamedTuple):
    bundle: str
    widget_bundle: str
    team: str
    data_folder: str
    service_prefix: str
    app_group: str
    shared_group: str
    widget: bool


def identity(config: dict, source: str) -> Identity:
    """The names a build carries. Anything doubtful stops the generation: built with another name, the app
    is a second, empty one beside the installed copy, or cannot read what the installed copy saved."""
    def refuse(message: str):
        raise SystemExit(f"{source}: {message}")

    unknown = sorted(key for key in config if key not in FIELDS and not key.startswith("_"))
    if unknown:
        refuse(f"unknown field {', '.join(unknown)}; a misspelt one would silently build with the public names")

    def text(key: str, default: str, pattern: str, hint: str = "") -> str:
        value = config.get(key) or default
        if value and not (isinstance(value, str) and re.fullmatch(pattern, value)):
            refuse(f"{key} is not usable{': ' + hint if hint else ''}")
        return value

    bundle = text("bundleId", PUBLIC_BUNDLE_ID, BUNDLE_ID)
    team = text("team", "", r"[A-Z0-9]{10}", "an Apple team id is 10 letters and digits")
    data_folder = text("dataFolder", "Hub", r"[A-Za-z0-9][A-Za-z0-9 _.-]{0,63}", "one folder name")
    prefix = text("keychainServicePrefix", "hub", r"[A-Za-z0-9][A-Za-z0-9.-]{0,127}")
    hint = "write it with the team prefix, TEAMID.name"
    app_group = text("appKeychainGroup", f"{team}.{bundle}" if team else "", KEYCHAIN_GROUP, hint)
    shared_group = text("sharedKeychainGroup", f"{team}.{bundle}.shared" if team else "", KEYCHAIN_GROUP, hint)
    if not team and (app_group or shared_group):
        refuse("a Keychain group needs a team")
    if app_group and app_group == shared_group:
        refuse("appKeychainGroup and sharedKeychainGroup must differ, or the widget could read the hub token")
    widget = config.get("widget", bool(team))
    if not isinstance(widget, bool):
        refuse("widget is true or false")
    if widget and not team:
        refuse("the widget reads the app's summary from a shared Keychain group, so widget needs a team")
    widget_bundle = text("widgetBundleId", f"{bundle}.HubWidgets", BUNDLE_ID)
    return Identity(bundle, widget_bundle, team, data_folder, prefix, app_group, shared_group, widget)


def read_json(path: Path):
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError) as error:
        raise SystemExit(f"{path}: {error}")


def stage_profile(profile: Path) -> list[Path]:
    """Copies the profile's files into STAGE under the names the app looks for, and returns them."""
    wanted: dict[str, Path] = {}

    def take(path: Path, name: str) -> None:
        if name in wanted:
            raise SystemExit(f"{profile}: two files would both be bundled as {name}")
        wanted[name] = path

    def files(folder: str) -> list[Path]:
        entries = sorted((profile / folder).glob("*"))
        # A placeholder is all there is of a file iCloud has not downloaded; skipping it would build without it.
        waiting = [p.name for p in entries if p.name.startswith(".") and p.name.endswith(".icloud")]
        if waiting:
            raise SystemExit(f"{profile / folder}: still in iCloud, download first: {', '.join(waiting)}")
        return [p for p in entries if p.is_file() and not p.name.startswith(".")]

    for folder, name in (("plan", "PersonalPlan.json"), ("cards", "CardsPersonal.json")):
        for path in files(folder):
            if path.name == name:
                take(path, name)
    for path in files("documents"):
        if path.suffix.lower() == ".pdf":
            take(path, path.name)
    for path in files("media"):
        take(path, path.name)
    renamed = {"resume.tex": "PersonalResume.tex", "resume.pdf": "PersonalResume.pdf",
               "facts.json": "PersonalResumeFacts.json", "name.txt": "PersonalResumeName.txt"}
    for path in files("resume"):
        name = renamed.get(path.name, path.name)
        if name in renamed.values():
            take(path, name)
    # A seed that does not parse would be bundled and silently ignored by the app.
    for name, path in wanted.items():
        if name in ("PersonalPlan.json", "CardsPersonal.json", "PersonalResumeFacts.json"):
            read_json(path)

    shutil.rmtree(STAGE, ignore_errors=True)
    STAGE.mkdir(parents=True)
    for name, path in wanted.items():
        shutil.copyfile(path, STAGE / name)
    return [STAGE / name for name in sorted(wanted)]


def ident(name: str) -> str:
    return hashlib.sha1(name.encode()).hexdigest()[:24].upper()


def q(value: str) -> str:
    return '"' + value.replace('\\', '\\\\').replace('"', '\\"') + '"'


def entry(key: str, value: str) -> str:
    return f"\t\t{ident(key)} /* {key} */ = {value};\n"


sources = sorted(APP.rglob("*.swift"))
shared_sources = sorted(SHARED.glob("*.swift"))
widget_sources = sorted(WIDGETS.glob("*.swift"))
test_sources = sorted(TESTS.glob("*.swift"))
ui_test_sources = sorted(UI_TESTS.glob("*.swift"))
example = APP / "Resources/ExamplePlan.json"
if not example.exists():
    raise SystemExit("Missing required Hub/Resources/ExamplePlan.json")
# The fictional rich seed behind the DEBUG-only -HubDemoRich launch argument (screenshot tours).
# DemoWalkthrough.mp4 is the fictional 12-second clip the demo seed's walkthrough plays (UI tests, tours).
resources = [example, APP / "Resources/DemoRichPlan.json", APP / "Resources/DemoWalkthrough.mp4", APP / "Resources/PrivacyInfo.xcprivacy"]
# The fictional résumé the sample data and the tests use.
resources += [APP / "Resources" / name for name in ("DemoResume.tex", "DemoResume.pdf", "DemoResumeFacts.json", "DemoResumeName.txt")]
assets = APP / "Resources/Assets.xcassets"
if assets.is_dir():
    resources.append(assets)
# Icon Composer document drawn by Design/icon/hub_icon.py; actool compiles it beside the catalog.
app_icon = APP / "Resources/AppIcon.icon"
if app_icon.is_dir():
    resources.append(app_icon)


def staged_personal_files() -> list[Path]:
    personal = APP / "Resources/PersonalPlan.json"
    if not personal.is_file():
        raise SystemExit("--personal requires Hub/Resources/PersonalPlan.json")
    found = [personal]
    brochure = APP / "Resources/PropertyPlan.jpg"
    if brochure.is_file():
        found.append(brochure)
    # Optional: a personal build without a staged cards seed falls back to the example cards in Core.
    cards_seed = APP / "Resources/CardsPersonal.json"
    if cards_seed.is_file():
        found.append(cards_seed)
    # Bundled at the app's top level under their own names, which HomeDocument.bundledFile names.
    # The house walkthrough video too, when one is dropped here (HouseWalkthrough.file names it); git ignores it.
    return found + sorted(path for path in PERSONAL_DOCUMENTS.glob("*") if path.is_file() and path.suffix.lower() in (".pdf", ".mp4", ".mov", ".m4v"))


if not sources or not test_sources or not ui_test_sources:
    raise SystemExit("App, unit test, and UI test sources are required")


def generate(project: Path, who: Identity, private_files: list[Path]) -> None:
    widget = who.widget
    app_resources = resources + private_files
    names = [path.name for path in app_resources] + ["Info.plist"]
    clashes = sorted({name for name in names if names.count(name) > 1})
    if clashes:
        raise SystemExit(f"Two resources would share a name in the app: {', '.join(clashes)}")
    if not all(path.is_dir() if path.suffix in (".xcassets", ".icon") else path.is_file() for path in app_resources):
        raise SystemExit("Missing app resource")
    targets = tuple(name for name in TARGETS if widget or name != "HubWidgets")
    widgets_built = widget_sources if widget else []
    app_files = sources + app_resources
    configuration_files = [APP / "Info.plist"] + ([APP / "Hub.entitlements"] if who.team else []) \
        + ([WIDGETS / "Info.plist", WIDGETS / "HubWidgets.entitlements"] if widget else [])
    groups = {
        "root": [], "Hub": [], "Views": [], "Resources": [], "HubTests": [], "HubUITests": [], "Shared": [], "HubWidgets": [],
        "PersonalDocuments": [], "Profile": [],
    }
    objects: list[str] = []

    for path in app_files + shared_sources + widgets_built + test_sources + ui_test_sources + configuration_files:
        rel = path.relative_to(ROOT).as_posix()
        group = "Profile" if path.parent == STAGE else "PersonalDocuments" if rel.startswith("PersonalDocuments/") else "Views" if "/Views/" in rel else "Resources" if "/Resources/" in rel else "HubTests" if rel.startswith("HubTests/") else "HubUITests" if rel.startswith("HubUITests/") else "Shared" if rel.startswith("Shared/") else "HubWidgets" if rel.startswith("HubWidgets/") else "Hub"
        groups[group].append(rel)
        filetype = "sourcecode.swift" if path.suffix == ".swift" else "folder.assetcatalog" if path.suffix == ".xcassets" else "folder.iconcomposer.icon" if path.suffix == ".icon" else "text.plist.xml" if path.suffix in (".xcprivacy", ".plist", ".entitlements") else "image.jpeg" if path.suffix.lower() in (".jpg", ".jpeg") else "com.adobe.pdf" if path.suffix.lower() == ".pdf" else "video.quicktime" if path.suffix.lower() == ".mov" else "video.mp4" if path.suffix.lower() in (".mp4", ".m4v") else "image.png" if path.suffix.lower() == ".png" else "text" if path.suffix.lower() in (".tex", ".txt") else "text.json" if path.suffix.lower() == ".json" else "file"
        # Paths are relative to the file's group folder, so sources in subfolders such as
        # Views/Design resolve without a group per folder.
        group_dir = {"Views": APP / "Views", "Resources": APP / "Resources", "Hub": APP, "HubTests": TESTS,
                     "HubUITests": UI_TESTS, "Shared": SHARED, "HubWidgets": WIDGETS, "PersonalDocuments": PERSONAL_DOCUMENTS, "Profile": STAGE}[group]
        objects.append(entry("file:" + rel, "{isa = PBXFileReference; lastKnownFileType = " + filetype + "; path = " + q(path.relative_to(group_dir).as_posix()) + "; sourceTree = \"<group>\"; }"))
        if path in configuration_files:
            continue
        objects.append(entry("build:" + rel, "{isa = PBXBuildFile; fileRef = " + ident("file:" + rel) + " /* " + path.name + " */; }"))

    for name in targets:
        objects.append(entry("product:" + name, "{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = " + name + ".app; sourceTree = BUILT_PRODUCTS_DIR; }" if name == "Hub" else "{isa = PBXFileReference; explicitFileType = \"wrapper.app-extension\"; includeInIndex = 0; path = HubWidgets.appex; sourceTree = BUILT_PRODUCTS_DIR; }" if name == "HubWidgets" else "{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = " + name + ".xctest; sourceTree = BUILT_PRODUCTS_DIR; }"))

    objects.append(entry("package:Core", "{isa = XCLocalSwiftPackageReference; relativePath = Core; }"))
    objects.append(entry("package-product:HubCore", "{isa = XCSwiftPackageProductDependency; package = " + ident("package:Core") + " /* Core */; productName = HubCore; }"))
    objects.append(entry("build:HubCore", "{isa = PBXBuildFile; productRef = " + ident("package-product:HubCore") + " /* HubCore */; }"))
    objects.append(entry("build:HubCoreTests", "{isa = PBXBuildFile; productRef = " + ident("package-product:HubCore") + " /* HubCore */; }"))
    objects.append(entry("proxy:app", "{isa = PBXContainerItemProxy; containerPortal = " + ident("project") + " /* Project object */; proxyType = 1; remoteGlobalIDString = " + ident("target:Hub") + "; remoteInfo = Hub; }"))
    objects.append(entry("dependency:app", "{isa = PBXTargetDependency; target = " + ident("target:Hub") + " /* Hub */; targetProxy = " + ident("proxy:app") + " /* PBXContainerItemProxy */; }"))

    if widget:
        objects.append(entry("proxy:widget", "{isa = PBXContainerItemProxy; containerPortal = " + ident("project") + "; proxyType = 1; remoteGlobalIDString = " + ident("target:HubWidgets") + "; remoteInfo = HubWidgets; }"))
        objects.append(entry("dependency:widget", "{isa = PBXTargetDependency; target = " + ident("target:HubWidgets") + "; targetProxy = " + ident("proxy:widget") + "; }"))
        objects.append(entry("build:embed-widget", "{isa = PBXBuildFile; fileRef = " + ident("product:HubWidgets") + "; settings = {ATTRIBUTES = (CodeSignOnCopy, RemoveHeadersOnCopy); }; }"))
        objects.append(entry("phase:embed-widgets", "{isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = \"\"; dstSubfolderSpec = 13; files = (" + ident("build:embed-widget") + "); name = \"Embed App Extensions\"; runOnlyForDeploymentPostprocessing = 0; }"))
    for path in shared_sources if widget else []:
        rel = path.relative_to(ROOT).as_posix()
        objects.append(entry("build:widget:" + rel, "{isa = PBXBuildFile; fileRef = " + ident("file:" + rel) + "; }"))
    if widget:
        for path in WIDGET_CORE_SOURCES:
            rel = path.relative_to(ROOT).as_posix()
            objects.append(entry("file:" + rel, "{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = " + q(path.name) + "; path = " + q(rel) + "; sourceTree = SOURCE_ROOT; }"))
            objects.append(entry("build:widget:" + rel, "{isa = PBXBuildFile; fileRef = " + ident("file:" + rel) + "; }"))

    def refs(paths: list[Path], prefix: str) -> str:
        return "(" + ", ".join(ident(prefix + path.relative_to(ROOT).as_posix()) + " /* " + path.name + " */" for path in paths) + ")"

    def phase(key: str, isa: str, paths: list[Path], name: str = "") -> None:
        extra = "name = " + q(name) + "; " if name else ""
        objects.append(entry(key, "{isa = " + isa + "; buildActionMask = 2147483647; files = " + refs(paths, "build:") + "; " + extra + "runOnlyForDeploymentPostprocessing = 0; }"))

    phase("phase:app-sources", "PBXSourcesBuildPhase", sources + shared_sources)
    if widget:
        objects.append(entry("phase:widget-sources", "{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (" + ", ".join([ident("build:" + path.relative_to(ROOT).as_posix()) for path in widget_sources] + [ident("build:widget:" + path.relative_to(ROOT).as_posix()) for path in shared_sources + WIDGET_CORE_SOURCES]) + "); runOnlyForDeploymentPostprocessing = 0; }"))
        objects.append(entry("phase:widget-frameworks", "{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0; }"))
    phase("phase:app-resources", "PBXResourcesBuildPhase", app_resources)
    phase("phase:test-sources", "PBXSourcesBuildPhase", test_sources)
    phase("phase:ui-test-sources", "PBXSourcesBuildPhase", ui_test_sources)
    objects.append(entry("phase:app-frameworks", "{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (" + ident("build:HubCore") + " /* HubCore */); runOnlyForDeploymentPostprocessing = 0; }"))
    objects.append(entry("phase:test-frameworks", "{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (" + ident("build:HubCoreTests") + " /* HubCore */); runOnlyForDeploymentPostprocessing = 0; }"))
    objects.append(entry("phase:ui-test-frameworks", "{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0; }"))

    # The two private groups exist only in a local project, and the widget's only where it is built.
    document_groups = tuple(name for name in ("PersonalDocuments", "Profile") if groups[name])
    widget_groups = ("HubWidgets",) if widget else ()
    for name in ("Views", "Resources", "Hub", "Shared", *widget_groups, "HubTests", "HubUITests", *document_groups):
        children = []
        if name == "Hub":
            children += [("group:Views", "Views"), ("group:Resources", "Resources")]
        children += [("file:" + path, Path(path).name) for path in groups[name]]
        if name == "Shared" and widget:
            children += [("file:" + path.relative_to(ROOT).as_posix(), path.name) for path in WIDGET_CORE_SOURCES]
        joined = ", ".join(ident(key) + " /* " + label + " */" for key, label in children)
        objects.append(entry("group:" + name, "{isa = PBXGroup; children = (" + joined + "); path = " + q(STAGE.relative_to(ROOT).as_posix() if name == "Profile" else name) + "; sourceTree = \"<group>\"; }"))
    objects.append(entry("group:Products", "{isa = PBXGroup; children = (" + ", ".join(ident("product:" + x) + " /* " + x + " */" for x in targets) + "); name = Products; sourceTree = \"<group>\"; }"))
    objects.append(entry("group:root", "{isa = PBXGroup; children = (" + ", ".join(ident("group:" + x) + " /* " + x + " */" for x in ("Hub", "Shared", *widget_groups, "HubTests", "HubUITests", *document_groups, "Products")) + "); sourceTree = \"<group>\"; }"))

    common_settings = {
        "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "48",
        "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
        "IPHONEOS_DEPLOYMENT_TARGET": "27.0",
        "MARKETING_VERSION": "3.3",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SDKROOT": "iphoneos",
        "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
        "SWIFT_VERSION": "6.0",
        "TARGETED_DEVICE_FAMILY": "1,2",
    }
    if who.team:
        common_settings["DEVELOPMENT_TEAM"] = who.team
    # HubBuildConfig and BackupInventory read these from Info.plist. The widget needs the same two names the app
    # does, or it would look for the summary under another service.
    build_names = {
        "HUB_DATA_FOLDER": who.data_folder,
        "HUB_KEYCHAIN_SERVICE_PREFIX": who.service_prefix,
        "HUB_SHARED_KEYCHAIN_ACCESS_GROUP": who.shared_group,
    }
    app_settings = {
        **common_settings, **build_names,
        # The app's own keychain group (its application identifier) for the hub token and statement
        # passwords; HubKeychain pins it so they never land in the widget's shared group above. Empty without
        # a team: there is then no shared group, and the default group is the app's own.
        "HUB_APP_KEYCHAIN_ACCESS_GROUP": who.app_group,
        "ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS": "YES",
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        # Without it the app's tint is system blue, about 3.6:1 on the grouped page; the colour set holds
        # HubTheme.actionText's shades.
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "DEFINES_MODULE": "YES",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": "Hub/Info.plist",
        "INFOPLIST_KEY_LSApplicationCategoryType": "public.app-category.finance",
        "INFOPLIST_KEY_UIApplicationSupportsDocumentBrowser": "NO",
        "PRODUCT_BUNDLE_IDENTIFIER": who.bundle,
    }
    if who.team:
        app_settings["CODE_SIGN_ENTITLEMENTS"] = "Hub/Hub.entitlements"
    widget_settings = {
        **common_settings, **build_names,
        "APPLICATION_EXTENSION_API_ONLY": "YES",
        "CODE_SIGN_ENTITLEMENTS": "HubWidgets/HubWidgets.entitlements",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": "HubWidgets/Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks",
        "PRODUCT_BUNDLE_IDENTIFIER": who.widget_bundle,
        "SKIP_INSTALL": "YES",
    }
    test_settings = {**common_settings, "PRODUCT_BUNDLE_IDENTIFIER": who.bundle + "Tests", "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/Hub.app/Hub", "BUNDLE_LOADER": "$(TEST_HOST)", "GENERATE_INFOPLIST_FILE": "YES"}
    ui_test_settings = {**common_settings, "PRODUCT_BUNDLE_IDENTIFIER": who.bundle + "UITests", "TEST_TARGET_NAME": "Hub", "GENERATE_INFOPLIST_FILE": "YES"}

    project_settings = {"CLANG_ENABLE_MODULES": "YES", "IPHONEOS_DEPLOYMENT_TARGET": "27.0", "SDKROOT": "iphoneos", "SWIFT_VERSION": "6.0", "SWIFT_STRICT_CONCURRENCY": "complete"}

    def setting_text(settings: dict[str, str]) -> str:
        return " ".join(key + " = " + q(value) + ";" for key, value in sorted(settings.items()))

    for config in ("Debug", "Release"):
        for scope, settings in (("project", project_settings), ("Hub", app_settings), ("HubWidgets", widget_settings), ("HubTests", test_settings), ("HubUITests", ui_test_settings)):
            if scope == "HubWidgets" and not widget:
                continue
            chosen = dict(settings)
            if scope == "project":
                chosen["SWIFT_OPTIMIZATION_LEVEL"] = "-Onone" if config == "Debug" else "-O"
                chosen["ONLY_ACTIVE_ARCH"] = "YES" if config == "Debug" else "NO"
                chosen["ENABLE_TESTABILITY"] = "YES" if config == "Debug" else "NO"
                chosen["DEBUG_INFORMATION_FORMAT"] = "dwarf" if config == "Debug" else "dwarf-with-dsym"
            if scope != "project":
                # The widget does not link HubCore: it compiles the few files it needs, and its flag says so.
                flags = (["DEBUG"] if config == "Debug" else []) + (["HUB_WIDGET"] if scope == "HubWidgets" else [])
                chosen["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = " ".join(flags)
            objects.append(entry("config:" + scope + ":" + config, "{isa = XCBuildConfiguration; buildSettings = {" + setting_text(chosen) + "}; name = " + config + "; }"))

    for scope in ("project", *targets):
        objects.append(entry("configlist:" + scope, "{isa = XCConfigurationList; buildConfigurations = (" + ", ".join(ident("config:" + scope + ":" + config) + " /* " + config + " */" for config in ("Debug", "Release")) + "); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }"))

    for name, phases, extra in (
        ("Hub", ["phase:app-sources", "phase:app-frameworks", "phase:app-resources"] + (["phase:embed-widgets"] if widget else []), "packageProductDependencies = (" + ident("package-product:HubCore") + " /* HubCore */);"),
        ("HubTests", ["phase:test-sources", "phase:test-frameworks"], "packageProductDependencies = (" + ident("package-product:HubCore") + " /* HubCore */);"),
        ("HubUITests", ["phase:ui-test-sources", "phase:ui-test-frameworks"], ""),
        ("HubWidgets", ["phase:widget-sources", "phase:widget-frameworks"], ""),
    ):
        if name == "HubWidgets" and not widget:
            continue
        phase_refs = ", ".join(ident(x) + " /* " + x + " */" for x in phases)
        objects.append(entry("target:" + name, "{isa = PBXNativeTarget; buildConfigurationList = " + ident("configlist:" + name) + " /* Build configuration list */; buildPhases = (" + phase_refs + "); buildRules = (); dependencies = " + (("(" + ident("dependency:widget") + ")" if widget else "()") if name == "Hub" else "()" if name == "HubWidgets" else "(" + ident("dependency:app") + " /* Hub */)") + "; name = " + name + "; productName = " + name + "; productReference = " + ident("product:" + name) + " /* " + name + " */; productType = \"" + ("com.apple.product-type.application" if name == "Hub" else "com.apple.product-type.app-extension" if name == "HubWidgets" else "com.apple.product-type.bundle.ui-testing" if name == "HubUITests" else "com.apple.product-type.bundle.unit-test") + "\"; " + extra + " }"))

    objects.append(entry("project", "{isa = PBXProject; attributes = {BuildIndependentTargetsInParallel = YES; LastUpgradeCheck = 2700; TargetAttributes = {" + ident("target:Hub") + " = {CreatedOnToolsVersion = 27.2;}; " + ident("target:HubTests") + " = {CreatedOnToolsVersion = 27.2; TestTargetID = " + ident("target:Hub") + ";}; " + ident("target:HubUITests") + " = {CreatedOnToolsVersion = 27.2; TestTargetID = " + ident("target:Hub") + ";};}; }; buildConfigurationList = " + ident("configlist:project") + " /* Build configuration list */; compatibilityVersion = \"Xcode 16.0\"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base); mainGroup = " + ident("group:root") + " /* Main group */; packageReferences = (" + ident("package:Core") + " /* Core */); productRefGroup = " + ident("group:Products") + " /* Products */; projectDirPath = \"\"; projectRoot = \"\"; targets = (" + ident("target:Hub") + " /* Hub */, " + ident("target:HubTests") + " /* HubTests */, " + ident("target:HubUITests") + " /* HubUITests */" + (", " + ident("target:HubWidgets") + " /* HubWidgets */" if widget else "") + "); }"))

    project.mkdir(exist_ok=True)
    (project / "project.pbxproj").write_text("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 56;\n\tobjects = {\n" + "".join(objects) + "\t};\n\trootObject = " + ident("project") + " /* Project object */;\n}\n")
    scheme_dir = project / "xcshareddata/xcschemes"
    scheme_dir.mkdir(parents=True, exist_ok=True)
    target_id = ident("target:Hub")
    test_id = ident("target:HubTests")
    ui_test_id = ident("target:HubUITests")
    scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
    <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target_id}" BuildableName="Hub.app" BlueprintName="Hub" ReferencedContainer="container:{project.name}"/></BuildActionEntry>
  </BuildActionEntries></BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.Posix"><Testables><TestableReference skipped="NO"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{test_id}" BuildableName="HubTests.xctest" BlueprintName="HubTests" ReferencedContainer="container:{project.name}"/></TestableReference><TestableReference skipped="NO"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ui_test_id}" BuildableName="HubUITests.xctest" BlueprintName="HubUITests" ReferencedContainer="container:{project.name}"/></TestableReference></Testables></TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.Posix" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target_id}" BuildableName="Hub.app" BlueprintName="Hub" ReferencedContainer="container:{project.name}"/></BuildableProductRunnable></LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target_id}" BuildableName="Hub.app" BlueprintName="Hub" ReferencedContainer="container:{project.name}"/></BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
'''
    (scheme_dir / "Hub.xcscheme").write_text(scheme)
    print(f"Generated {project.name} with {len(sources)} app sources, {len(shared_sources)} shared sources, {len(widgets_built)} widget sources, {len(test_sources)} unit test sources, {len(ui_test_sources)} UI test sources, and {len(app_resources)} resources")
    print(f"  bundle id {who.bundle}, team {who.team or 'none'}, data folder {who.data_folder}, Keychain prefix {who.service_prefix}, widget {'yes' if widget else 'no'}")


def main() -> None:
    profile = Path(args.profile).expanduser() if args.profile else None
    if profile and not profile.is_dir():
        raise SystemExit(f"--profile {args.profile}: no such folder")
    if profile and (profile / ".build.json.icloud").exists():
        raise SystemExit(f"{profile}: build.json is still in iCloud, download it first")
    candidates = ([profile / "build.json"] if profile else []) + [ROOT / "Hub.local.json"]
    chosen = next((path for path in candidates if path.is_file()), None)
    public = identity({}, "defaults")
    who = identity(read_json(chosen), chosen.name) if chosen else public
    if args.personal and not chosen:
        raise SystemExit("--personal needs your names: put your build.json at the repository root as Hub.local.json, "
                         "or use --profile <folder with build.json>. Under the public names it would install a "
                         "second, empty app beside yours.")

    generate(ROOT / "Hub.xcodeproj", public, [])
    if chosen or profile:
        private_files = stage_profile(profile) if profile else staged_personal_files() if args.personal else []
        generate(ROOT / "Hub-local.xcodeproj", who, private_files)
        print(f"  identity from {chosen if chosen else 'the public defaults (no build.json)'}; "
              f"private files: {len(private_files)}")
        print("Build Hub-local.xcodeproj for your own phone; Hub.xcodeproj stays public.")


main()
