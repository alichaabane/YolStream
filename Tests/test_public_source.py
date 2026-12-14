import contextlib
import io
import json
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import unittest
from unittest import mock
from urllib.parse import urlsplit

from scripts import verify_apple

ROOT = Path(__file__).resolve().parents[1]
IGNORED = {".git", ".build", "__pycache__", "DerivedData", "YolStream.xcodeproj"}
TEXT_TYPES = {".swift", ".py", ".md", ".plist", ".entitlements", ".json", ".m3u",
              ".xcconfig", ".example"}
CARPLAY_ROLE = "CPTemplateApplicationSceneSessionRoleApplication"


def source_tree():
    return [p for p in ROOT.rglob("*") if (p.is_file() or p.is_symlink())
            and not IGNORED.intersection(p.relative_to(ROOT).parts)
            and not p.name.endswith(".local.xcconfig")]


class PublicSourceTests(unittest.TestCase):
    def setUp(self):
        self.project = json.loads((ROOT / "project.json").read_text(encoding="utf-8"))
        self.phone = self.project["targets"]["YolStream"]
        self.car = self.project["targets"]["YolStreamCarPlayNavigation"]

    def test_source_paths_are_local_and_include_app_entry_point(self):
        for target in self.project["targets"].values():
            for source in target["sources"]:
                relative = Path(source["path"])
                self.assertFalse(relative.is_absolute())
                self.assertNotIn("..", relative.parts)
                self.assertTrue((ROOT / relative).is_dir())
        app = ROOT / "App/YolStreamApp.swift"
        self.assertIn("@main", app.read_text(encoding="utf-8"))
        self.assertNotIn("packages", self.project)
        self.assertNotIn("include", self.project)

    def test_default_scheme_builds_only_the_unsigned_phone(self):
        build = self.project["schemes"]["YolStream"]["build"]["targets"]
        self.assertEqual(build, {"YolStream": "all"})
        self.assertEqual(self.project["settings"]["base"]["CODE_SIGNING_ALLOWED"], "NO")
        self.assertEqual(self.project["options"]["deploymentTarget"]["iOS"], "27.0")
        self.assertNotIn("CODE_SIGN_ENTITLEMENTS", self.phone["settings"]["base"])
        flags = self.phone["settings"]["base"].get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "")
        self.assertNotIn("CARSTREAM_NAVIGATION_ADAPTER", flags)
        excludes = next(source["excludes"] for source in self.phone["sources"]
                        if source["path"] == "Sources")
        for name in ("NavigationCarPlaySceneDelegate", "NavigationCarPlayMenuCoordinator"):
            self.assertIn(f"CarPlay/{name}.swift", excludes)
        phone_info = self.phone["settings"]["base"]["INFOPLIST_FILE"]
        self.assertNotIn(CARPLAY_ROLE, (ROOT / phone_info).read_text(encoding="utf-8"))

    def test_optional_target_has_only_navigation_entitlement(self):
        build = self.project["schemes"]["YolStreamCarPlayNavigation"]["build"]["targets"]
        self.assertEqual(build, {"YolStreamCarPlayNavigation": "all"})
        settings = self.car["settings"]["base"]
        with (ROOT / settings["CODE_SIGN_ENTITLEMENTS"]).open("rb") as file:
            self.assertEqual(plistlib.load(file), {"com.apple.developer.carplay-maps": True})
        with (ROOT / settings["INFOPLIST_FILE"]).open("rb") as file:
            info = plistlib.load(file)
        configs = info["UIApplicationSceneManifest"]["UISceneConfigurations"]
        self.assertEqual(list(configs), [CARPLAY_ROLE])
        self.assertEqual(configs[CARPLAY_ROLE][0]["UISceneDelegateClassName"],
                         "$(PRODUCT_MODULE_NAME).NavigationCarPlaySceneDelegate")
        self.assertIn("CARSTREAM_NAVIGATION_ADAPTER", settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"])

    def test_native_scene_attaches_the_map_without_media_dependencies(self):
        scene = (ROOT / "Sources/CarPlay/NavigationCarPlaySceneDelegate.swift").read_text(
            encoding="utf-8")
        self.assertIn("window.rootViewController = map", scene)
        self.assertIn("window.rootViewController = nil", scene)
        self.assertIn("CPSessionConfiguration(delegate: self)", scene)
        for excluded in ("AVPlayer", "WebKit", "YolStreamSession", "ScreenCaptureKit",
                         "NavigationRoutePresentation", "VideoPlaybackSession"):
            self.assertNotIn(excluded, scene)
        menu = (ROOT / "Sources/CarPlay/NavigationCarPlayMenuCoordinator.swift").read_text(
            encoding="utf-8")
        self.assertIn("[featureButton(.navigation)]", menu)

    def test_app_has_no_dependency_on_excluded_lab_features(self):
        banned = re.compile(
            r"\b(WebKitNavigationMapControls|NavigationRoutePresentationControls|NavigationRoutePresentation"
            r"|CarStreamRuntime|LocalVideoControl|LoopbackBridgeServer|CaptureSession|WhipPublisher)\b"
        )
        for directory in ("App", "Sources"):
            for path in (ROOT / directory).rglob("*.swift"):
                with self.subTest(path=path.relative_to(ROOT)):
                    self.assertIsNone(banned.search(path.read_text(encoding="utf-8")))

    def test_public_source_contains_text_only(self):
        for path in source_tree():
            relative = path.relative_to(ROOT)
            with self.subTest(path=relative):
                self.assertFalse(path.is_symlink())
                self.assertFalse(getattr(path.lstat(), "st_file_attributes", 0)
                                 & getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0))
                self.assertFalse({"builds", "certifications", "web", "archives"}.intersection(
                    part.lower() for part in relative.parts))
                if path.name not in {".gitattributes", ".gitignore", "LICENSE"}:
                    self.assertIn(path.suffix, TEXT_TYPES)
                content = path.read_bytes()
                self.assertNotIn(0, content, msg="Candidate contains a NUL byte.")
                content.decode("utf-8")

    def test_git_index_does_not_contain_local_or_signing_data(self):
        if not (ROOT / ".git").is_dir():
            return
        files = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT).decode().split("\0")
        excluded = {".p12", ".pfx", ".cer", ".mobileprovision", ".pem", ".key", ".ipa",
                    ".mp4", ".log", ".zip", ".png", ".jpg", ".pdf"}
        for name in filter(None, files):
            path = Path(name)
            self.assertNotIn(path.suffix.lower(), excluded)
            self.assertFalse(name.endswith(".local.xcconfig"))
            self.assertFalse(any(part.lower() in {".local", "certifications", "builds"}
                                 for part in path.parts))

    def test_license_and_third_party_notices_are_linked(self):
        license_text = (ROOT / "LICENSE").read_text(encoding="utf-8")
        self.assertTrue(license_text.startswith("MIT License\n"))
        self.assertIn("Permission is hereby granted", license_text)
        self.assertIn("Copyright (c) 2026 Ali Chaabane", license_text)
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn("](LICENSE)", readme)
        self.assertIn("](THIRD_PARTY_NOTICES.md)", readme)

    def test_apple_verifier_builds_both_targets_unsigned(self):
        with (
            mock.patch.object(verify_apple.platform, "system", return_value="Darwin"),
            mock.patch.object(verify_apple.shutil, "which", return_value="/opt/bin/xcodegen"),
            mock.patch.object(verify_apple.subprocess, "check_output",
                              side_effect=["Xcode 27.2\nBuild version 18C12\n", "27.2\n", "27.2\n"]),
            mock.patch.object(verify_apple.subprocess, "run") as commands,
            contextlib.redirect_stdout(io.StringIO()),
        ):
            commands.return_value.returncode = 0
            verify_apple.main()

        invocations = [call.args[0] for call in commands.call_args_list]
        self.assertEqual(invocations[0], ["xcodegen", "generate", "--spec", "project.json"])
        for command, scheme in zip(invocations[1:3], ("YolStream", "YolStreamCarPlayNavigation"), strict=True):
            self.assertEqual(command[0], "xcodebuild")
            self.assertEqual(command[command.index("-scheme") + 1], scheme)
            self.assertIn("CODE_SIGNING_ALLOWED=NO", command)
            self.assertIn("CODE_SIGNING_REQUIRED=NO", command)
            self.assertIn("CODE_SIGN_IDENTITY=", command)
        self.assertEqual(invocations[3][1:], ["scripts/run_swift_tests.py"])

    def test_only_workflow_template_is_present(self):
        workflow = ROOT / ".github/workflows"
        self.assertEqual([p.name for p in workflow.iterdir()], ["validate.yml.example"])
        self.assertIn("workflow_dispatch:", (workflow / "validate.yml.example").read_text())

    def test_sample_playlist_contains_only_the_reserved_example(self):
        lines = (ROOT / "Examples/sample.m3u").read_text().splitlines()
        self.assertEqual(lines[0], "#EXTM3U")
        self.assertTrue(lines[1].startswith("#EXTINF:"))
        url = urlsplit(lines[2])
        self.assertEqual((url.scheme, url.hostname), ("https", "example.invalid"))
        self.assertEqual(len(lines), 3)
        self.assertFalse(any((url.username, url.password, url.query, url.fragment)))

    def test_documentation_links_and_build_parameters_match(self):
        for file in (path for path in source_tree() if path.suffix == ".md"):
            for link in re.findall(r"\]\(([^)\s]+)\)", file.read_text(encoding="utf-8")):
                if not link.startswith(("https://", "#")):
                    target = (file.parent / link.split("#")[0]).resolve()
                    with self.subTest(file=file.relative_to(ROOT), link=link):
                        self.assertTrue(target.is_relative_to(ROOT) and target.is_file())
        guide = (ROOT / "docs/development/setup.md").read_text(encoding="utf-8")
        self.assertIn("xcodegen generate --spec project.json", guide)
        self.assertIn(self.project["options"]["deploymentTarget"]["iOS"], guide)
        self.assertIn(self.project["options"]["minimumXcodeGenVersion"], guide)


if __name__ == "__main__":
    unittest.main()
