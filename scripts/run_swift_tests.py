"""Compile and run the existing executable Swift regression suites."""
import argparse
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
NAV = "Sources/Navigation/"
BROWSER = "Sources/Browser/"
MEDIA = "Sources/Media/"
CORE = "Sources/Core/YolStreamFeature.swift"
DIAGNOSTICS = "Sources/Diagnostics/"
VIDEO = [DIAGNOSTICS + name + ".swift" for name in
         ("LocalVideoFrames", "LocalVideoTuning", "VideoPipelineProfile")]

PORTABLE = {
    "NavigationCoreTests": [NAV + "NavigationCore.swift"],
    "NavigationMenuTests": [CORE, NAV + "NavigationMenuContent.swift", NAV + "NavigationRecentDestinations.swift"],
    "YolStreamBrowserTests": [BROWSER + "YolStreamBrowserModel.swift", BROWSER + "YolStreamBrowserStartPage.swift"],
    "PlaybackRouteChangePolicyTests": [MEDIA + "PlaybackRouteChangePolicy.swift"],
    "YolStreamExternalDisplayDiagnosticTests": ["Sources/ExternalDisplay/ExternalDisplayDiagnostic.swift"],
    "ReceiverCredentialTests": [DIAGNOSTICS + "ReceiverCredential.swift", *VIDEO],
    "LocalVideoTuningTests": VIDEO,
    "LocalVideoFrameTests": VIDEO,
    "VideoPipelineProfileTests": VIDEO,
}
MACOS = {
    "IPTVPlaylistTests": [MEDIA + "IPTVPlaylist.swift"],
    "IPTVPlaybackRecoveryTests": [MEDIA + "IPTVPlaybackRecovery.swift"],
    "LocalVideoImportTests": [CORE, MEDIA + "LocalVideoImport.swift", MEDIA + "LocalVideoProbe.swift"],
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--portable", action="store_true", help="Run only Foundation and Observation suites.")
    args = parser.parse_args()
    is_macos = platform.system() == "Darwin"
    if is_macos:
        compiler = ["xcrun", "--sdk", "macosx", "swiftc"]
    else:
        swiftc = shutil.which("swiftc")
        if swiftc is None:
            parser.exit(1, "swiftc is required. Use Xcode on macOS or Swift 6.2 on Linux.\n")
        compiler = [swiftc]
    suites = dict(PORTABLE)
    if is_macos and not args.portable:
        suites.update(MACOS)
    passed = failed = 0
    with tempfile.TemporaryDirectory(prefix="yolstream-tests-") as build:
        for name, sources in suites.items():
            binary = Path(build) / name
            print(f"Running {name}", flush=True)
            command = [*compiler, "-swift-version", "5", "-parse-as-library", "-o", str(binary),
                       *sources, f"Tests/Swift/{name}.swift"]
            compiled = subprocess.run(command, cwd=ROOT, check=False)
            if compiled.returncode == 0 and subprocess.run([binary], check=False).returncode == 0:
                passed += 1
            else:
                failed += 1
    skipped = len(PORTABLE) + len(MACOS) - len(suites)
    for name in sorted(MACOS.keys() - suites.keys()):
        print(f"SKIP {name} (requires macOS SDK)")
    print(f"Swift suites: {passed} passed, {failed} failed, {skipped} skipped")
    return int(failed != 0)


if __name__ == "__main__":
    raise SystemExit(main())
