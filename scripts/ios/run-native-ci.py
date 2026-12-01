"""Run the regular native CI checks inside the managed Primary iPhone session."""

from collections import deque
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import signal
import subprocess
import sys


REPO = Path(__file__).resolve().parents[2]
IOS_SESSION = Path.home() / ".local/bin/dev-ios-session"
MANAGED = Path("/Volumes/DataSSD/BuildArtifacts/managed")
REGISTRY = Path.home() / ".local/state/dev-storage-guard/artifacts.list"
PROJECT = "apps/ios/Leafhour.xcodeproj"


def execute(args, **options):
    return subprocess.run(args, cwd=REPO, check=True, **options)


def output(args):
    return execute(args, capture_output=True, text=True).stdout.strip()


def admit():
    if (os.environ.get("RUNNER_ENVIRONMENT") != "self-hosted"
            or platform.system() != "Darwin" or platform.machine() != "arm64"
            or os.environ.get("GITHUB_REPOSITORY") != "getyak/leafhour"):
        raise SystemExit("This job requires a self-hosted Leafhour Apple Silicon worker.")

    route = os.environ["LEAFHOUR_MAC_CI_ROUTE"]
    sha = os.environ["GITHUB_SHA"]
    ref = os.environ["GITHUB_REF"]
    event_name = os.environ["GITHUB_EVENT_NAME"]
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    repo = event["repository"]
    if repo["full_name"] != "getyak/leafhour" or repo["private"] is not True:
        raise SystemExit("Use the private Leafhour repository.")
    if sha != output(["/usr/bin/git", "rev-parse", "HEAD"]):
        raise SystemExit("Checkout differs from the GitHub workflow commit.")

    if event_name == "pull_request":
        pull = event["pull_request"]
        head, base = pull["head"], pull["base"]
        parents = [
            line.removeprefix("parent ")
            for line in output(["/usr/bin/git", "cat-file", "commit", "HEAD"]).split("\n\n", 1)[0].splitlines()
            if line.startswith("parent ")
        ]
        if (not re.fullmatch(r"[0-9a-f]{40}", route) or head["sha"] != route
                or head["repo"]["full_name"] != repo["full_name"]
                or base["repo"]["full_name"] != repo["full_name"]
                or ref != f"refs/pull/{pull['number']}/merge"
                or parents != [base["sha"], head["sha"]]):
            raise SystemExit("The PR merge checkout does not match the reviewed head and base.")
    elif event_name == "push":
        if route != "enabled" or ref != "refs/heads/main" or event["after"] != sha:
            raise SystemExit("The push is not an enabled main run.")
    else:
        raise SystemExit("Unexpected event for the local native worker.")

    run_id = os.environ["GITHUB_RUN_ID"]
    attempt = os.environ["GITHUB_RUN_ATTEMPT"]
    if not all(re.fullmatch(r"[1-9][0-9]*", value) for value in (run_id, attempt)):
        raise SystemExit("Invalid run or attempt identifier.")
    if (REPO / "apps/ios/Config/Signing.local.xcconfig").exists():
        raise SystemExit("Native CI requires a clean checkout without local signing settings.")
    return f"org.leafhour.ci.native.r{run_id}.a{attempt}"


def external_output():
    root = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
    if not root.is_dir() or not root.is_relative_to(MANAGED) or root == MANAGED:
        raise SystemExit("RUNNER_TEMP must be inside the external runner artifact.")
    artifact = MANAGED / root.relative_to(MANAGED).parts[0]
    if (not artifact.name.startswith("ai-test-")
            or str(artifact) not in REGISTRY.read_text().splitlines()
            or root.stat().st_dev != MANAGED.stat().st_dev):
        raise SystemExit("Use an artifact registered by dev-storage-guard.")
    return root


def stage(root, name, args, env):
    with (root / f"leafhour-{name}.log").open("x") as log:
        result = subprocess.run(args, cwd=REPO, stdout=log, stderr=subprocess.STDOUT, env=env)
    with (root / f"leafhour-{name}.log").open(errors="replace") as log:
        print("".join(deque(log, maxlen=20)), end="", flush=True)
    if result.returncode:
        raise SystemExit(result.returncode)


def app_present(device, bundle):
    applications = output(["/usr/bin/xcrun", "simctl", "listapps", device])
    result = execute(
        ["/usr/bin/plutil", "-convert", "json", "-o", "-", "-"],
        input=applications, capture_output=True, text=True,
    )
    return bundle in json.loads(result.stdout)


def run_checks(root, bundle):
    if output([IOS_SESSION, "is-owner", "--profile", "primary"]) != "true":
        raise SystemExit("The Primary iPhone session is not owned by this job.")
    device = os.environ["IOS_SIMULATOR_ID"]
    execute(["/usr/bin/xcrun", "simctl", "bootstatus", device, "-b"])
    if app_present(device, bundle):
        raise SystemExit("The task bundle already exists on the selected device.")

    tmp = root / "leafhour-tmp"
    tmp.mkdir(exist_ok=True)
    fixtures = root / "leafhour-native-fixtures"
    fixtures.mkdir(exist_ok=True)
    env = {**os.environ, "TMPDIR": str(tmp), "LEAFHOUR_TEST_ROOT": str(fixtures)}

    def stop(signum, _frame):
        raise SystemExit(128 + signum)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    common = [
        "/usr/bin/xcodebuild", "-project", PROJECT, "-configuration", "Debug",
        "-derivedDataPath", str(root / "leafhour-ios"), "-jobs", "1",
        "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES", "CODE_SIGNING_ALLOWED=NO",
        "CODE_SIGNING_REQUIRED=NO", "DEVELOPMENT_TEAM=", f"LEAFHOUR_BUNDLE_ID={bundle}",
    ]
    destination = ["-destination", f"platform=iOS Simulator,id={device}", "-parallel-testing-enabled", "NO"]
    try:
        stage(root, "core", [
            "/usr/bin/swift", "test", "--package-path", "apps/ios/LeafhourCore",
            "--scratch-path", str(root / "leafhour-swift"), "--jobs", "1",
        ], env)
        stage(root, "ios", [
            *common, "-scheme", "Leafhour", "-sdk", "iphonesimulator",
            "-destination", "generic/platform=iOS Simulator", "build",
        ], env)
        info = root / "leafhour-ios/Build/Products/Debug-iphonesimulator/Leafhour.app/Info.plist"
        with info.open("rb") as stream:
            if plistlib.load(stream)["CFBundleIdentifier"] != bundle:
                raise SystemExit("The built app does not carry the task's isolated identity.")
        stage(root, "share", [
            *common, "-scheme", "LeafhourShareCards", *destination,
            "-resultBundlePath", str(root / "leafhour-share.xcresult"),
            "-only-testing:LeafhourShareCardTests/BookShareCardTests", "test",
        ], env)
        stage(root, "narration", [
            *common, "-scheme", "Leafhour", *destination,
            "-resultBundlePath", str(root / "leafhour-narration.xcresult"),
            "-only-testing:LeafhourAppTests/NaturalSpeechContinuityTests",
            "-only-testing:LeafhourAppTests/NaturalSpeechWindowTests",
            "-only-testing:LeafhourAppTests/NaturalSpeechPreparationTests",
            "-only-testing:LeafhourAppTests/ReaderPaginationTests/testChapterTailKeepsItsSourceLineWhenReaderControlsChangeHeight",
            "-only-testing:LeafhourAppTests/ReaderPaginationTests/testSavedPagedScalarAnchorRemainsVisibleAcrossFontWidthAndModeReflow",
            "test",
        ], env)
    finally:
        if app_present(device, bundle):
            execute(["/usr/bin/xcrun", "simctl", "uninstall", device, bundle])
            if app_present(device, bundle):
                raise SystemExit("The task bundle remains installed.")


def main():
    bundle = admit()
    root = external_output()
    if sys.argv[1:] == ["--inside-session"]:
        run_checks(root, bundle)
    elif len(sys.argv) == 1:
        execute([IOS_SESSION, "run", "--profile", "primary", "--", sys.executable, __file__, "--inside-session"])
    else:
        raise SystemExit("Unexpected native CI arguments.")


if __name__ == "__main__":
    main()
