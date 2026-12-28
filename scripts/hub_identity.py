"""The names a build carries, read from a build.json. scripts/generate_project.py builds with them and
scripts/hub_profile.py checks a profile with the same rules, so the two cannot disagree."""
from __future__ import annotations

import re
from typing import NamedTuple

PUBLIC_BUNDLE_ID = "io.github.ayush5harma.hub"
# Where the published build looks for releases. A build of your own looks nowhere unless it says where:
# following this repository would offer another person's build as yours.
PUBLIC_UPDATE_REPOSITORY = "ayush5harma/hub"
FIELDS = ("bundleId", "widgetBundleId", "team", "dataFolder", "keychainServicePrefix", "appKeychainGroup",
          "sharedKeychainGroup", "widget", "signing", "device", "features", "updateRepository")
BUNDLE_ID = r"[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+"
KEYCHAIN_GROUP = r"[A-Z0-9]{10}\.[A-Za-z0-9.-]+"
# AppUpdateRepository's rule (Core/Sources/HubCore/AppUpdate.swift): a name the app refuses would turn the
# check off without a word.
REPOSITORY_PART = r"(?!\.\.?(?:/|$))[A-Za-z0-9._-]+"
# What the template and examples have carried in place of a person's own values. A build made with one
# passed the check and then failed at signing or install.
EXAMPLE_TEAMS = ("ABCDE12345", "YOURTEAMID", "TEAMID1234", "XXXXXXXXXX", "1234567890", "0000000000")
EXAMPLE_ID = "com.example."


class Identity(NamedTuple):
    bundle: str
    widget_bundle: str
    team: str
    data_folder: str
    service_prefix: str
    app_group: str
    shared_group: str
    widget: bool
    update_repository: str


def identity(config: dict, source: str, own: bool = False) -> Identity:
    """The names a build carries. Anything doubtful stops the generation: built with another name, the app
    is a second, empty one beside the installed copy, or cannot read what the installed copy saved.
    `own` is a build of a person's profile, which may not borrow the published app's id when it signs."""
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

    for key in ("bundleId", "widgetBundleId", "appKeychainGroup", "sharedKeychainGroup"):
        if EXAMPLE_ID in str(config.get(key) or ""):
            refuse(f"{key} still holds the example {EXAMPLE_ID.rstrip('.')}: write an id of your own, such as "
                   "com.yourname.hub, or leave the field out")
    if config.get("team") in EXAMPLE_TEAMS:
        refuse("team is an example value: write your own 10-character Apple team id, or leave it empty")
    bundle = text("bundleId", PUBLIC_BUNDLE_ID, BUNDLE_ID)
    team = text("team", "", r"[A-Z0-9]{10}", "an Apple team id is 10 upper-case letters and digits")
    if own and team and not config.get("bundleId"):
        refuse("write bundleId, an id of your own such as com.yourname.hub: a build with your team must not "
               "take the published app's id")
    data_folder = text("dataFolder", "Hub", r"[A-Za-z0-9][A-Za-z0-9 _.-]{0,63}", "one folder name")
    prefix = text("keychainServicePrefix", "hub", r"[A-Za-z0-9][A-Za-z0-9.-]{0,127}")
    hint = "write it with the team prefix, TEAMID.name"
    app_group = text("appKeychainGroup", f"{team}.{bundle}" if team else "", KEYCHAIN_GROUP, hint)
    shared_group = text("sharedKeychainGroup", f"{team}.{bundle}.shared" if team else "", KEYCHAIN_GROUP, hint)
    if not team and (app_group or shared_group):
        refuse("a Keychain group needs a team")
    for key, group in (("appKeychainGroup", app_group), ("sharedKeychainGroup", shared_group)):
        if group and not group.startswith(f"{team}."):
            refuse(f"{key} must start with your team, {team}. : leave the field out to have it written for you")
    if app_group and app_group == shared_group:
        refuse("appKeychainGroup and sharedKeychainGroup must differ, or the widget could read the hub token")
    widget = config.get("widget", bool(team))
    if not isinstance(widget, bool):
        refuse("widget is true or false")
    if widget and not team:
        refuse("the widget reads the app's summary from a shared Keychain group, so widget needs a team")
    widget_bundle = text("widgetBundleId", f"{bundle}.HubWidgets", BUNDLE_ID)
    # iOS installs an extension only when its id is under the app's.
    if widget and not widget_bundle.startswith(bundle + "."):
        refuse(f"widgetBundleId must sit under bundleId: write {bundle}.HubWidgets, or leave the field out")
    updates = text("updateRepository", "", f"{REPOSITORY_PART}/{REPOSITORY_PART}",
                   "a GitHub repository written owner/name, or \"\" for no update check")
    return Identity(bundle, widget_bundle, team, data_folder, prefix, app_group, shared_group, widget, updates)
