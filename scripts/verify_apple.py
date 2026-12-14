"""Generate the project, build both iOS schemes unsigned and run the Swift suites."""
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def main():
    if platform.system() != "Darwin":
        sys.exit("Apple verification requires macOS with Xcode 27 and the iOS 27 SDK.")
    if not shutil.which("xcodegen"):
        sys.exit("Install XcodeGen 2.46.0 or later before running Apple verification.")

    xcode = subprocess.check_output(["xcodebuild", "-version"], cwd=ROOT, text=True)
    print(xcode, end="", flush=True)
    major = xcode.split()[1].partition(".")[0]
    if not major.isdecimal() or int(major) < 27:
        sys.exit("Select Xcode 27 or later before running Apple verification.")
    for sdk in ("iphoneos", "iphonesimulator"):
        version = subprocess.check_output(
            ["xcrun", "--sdk", sdk, "--show-sdk-version"], cwd=ROOT, text=True
        ).strip()
        print(f"{sdk} SDK {version}", flush=True)
        if int(version.partition(".")[0]) < 27:
            sys.exit(f"The {sdk} SDK must be 27 or later.")

    subprocess.run(["xcodegen", "generate", "--spec", "project.json"], cwd=ROOT, check=True)
    failures = []
    with tempfile.TemporaryDirectory(prefix="yolstream-xcode-") as derived_data:
        for scheme, destination in (
            ("YolStream", "generic/platform=iOS Simulator"),
            ("YolStreamCarPlayNavigation", "generic/platform=iOS"),
        ):
            print(f"Building {scheme} unsigned", flush=True)
            result = subprocess.run([
                "xcodebuild", "-project", "YolStream.xcodeproj", "-scheme", scheme,
                "-configuration", "Debug", "-destination", destination,
                "-derivedDataPath", str(Path(derived_data) / scheme),
                "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", "CODE_SIGN_IDENTITY=",
                "build",
            ], cwd=ROOT, check=False)
            if result.returncode:
                failures.append(scheme)

    swift = subprocess.run([sys.executable, "scripts/run_swift_tests.py"], cwd=ROOT, check=False)
    if swift.returncode:
        failures.append("Swift regression suites")
    if failures:
        sys.exit("Verification failed for " + ", ".join(failures))
    print("Both unsigned builds and all Swift regression suites passed.")


if __name__ == "__main__":
    main()
