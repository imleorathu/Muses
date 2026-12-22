"""Create a fresh directory of verified release assets. Run from the repo root."""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import zipfile

PACKAGE = "com.musesapp.muses"
CERT = "ddebe531c293fb4a84a0fa1423cb7d660d14c01ff444920990dcec255e689748"
ABIS = {"arm64-v8a", "armeabi-v7a", "x86_64"}


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def require(ok, message):
    if not ok:
        raise ValueError(message)


def inspect_apk(tools, apk, version, code, abi):
    verification = subprocess.check_output(
        [tools / "apksigner", "verify", "--print-certs", apk], text=True)
    require(re.findall(r"certificate SHA-256 digest: (\w+)", verification) == [CERT],
            "Unexpected APK signing identity")
    badging = subprocess.check_output([tools / "aapt", "dump", "badging", apk], text=True)
    require(f"package: name='{PACKAGE}' versionCode='{code}' versionName='{version}'" in badging
            and "application-debuggable" not in badging, "Invalid APK identity")
    with zipfile.ZipFile(apk) as archive:
        abis = {p.split("/")[1] for p in archive.namelist()
                if re.fullmatch(r"lib/[^/]+/libapp.so", p)}
        for target in abis:
            for lib in ("libflutter.so", "libmuses_mobile.so"):
                require(f"lib/{target}/{lib}" in archive.namelist(), "Missing native library")
    require(abis and abis <= ABIS and (abi == "universal" or {abi} == abis),
            "Incompatible APK contents")
    return sorted(abis)


def prepare(args):
    source = args.source
    metadata = json.loads((source / "output-metadata.json").read_text())
    require(metadata["applicationId"] == PACKAGE and metadata["variantName"] == "release",
            "Expected Muses production APK outputs")
    tools = Path(os.environ["ANDROID_HOME"]) / "build-tools" / args.build_tools
    output = args.output
    require(not output.exists(), "Choose a new output directory")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        stage = Path(temp)
        assets = []
        versions = {item["versionName"] for item in metadata["elements"]}
        require(len(versions) == 1, "Expected one version")
        version = versions.pop()
        require(re.fullmatch(r"(0|[1-9]\d{0,8})(\.(0|[1-9]\d{0,8})){2}", version),
                "Expected stable semantic version")
        for item in metadata["elements"]:
            abi = next((f["value"] for f in item["filters"] if f["filterType"] == "ABI"),
                       "universal")
            require(abi in ABIS | {"universal"} and not any(a["abi"] == abi for a in assets),
                    "Unexpected or duplicate ABI")
            code = item["versionCode"]
            require(0 <= args.minimum <= code and 0 < code <= 2100000000, "Invalid version code")
            filename = f"Muses-v{version}-{abi}.apk"
            apk = stage / filename
            shutil.copyfile(source / Path(item["outputFile"]).name, apk)
            targets = inspect_apk(tools, apk, version, code, abi)
            assets.append(dict(abi=abi, fileName=filename, supportedAbis=targets,
                               versionCode=code, size=apk.stat().st_size, sha256=sha256(apk)))
        manifest = dict(packageName=PACKAGE, version=version,
                        minimumSupportedVersionCode=args.minimum, critical=args.critical,
                        releaseDate=datetime.datetime.now(datetime.timezone.utc).date().isoformat(),
                        assets=assets)
        path = stage / "update-manifest.json"
        path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        subprocess.run(["java", "scripts/SignUpdate.java", path], check=True)
        (stage / "SHA256SUMS.txt").write_text(
            "".join(f"{a['sha256']}  {a['fileName']}\n" for a in assets))
        stage.rename(output)
        print(f"Ready for tag v{version} in {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--source", type=Path, default=Path("build/app/outputs/apk/release"))
    parser.add_argument("--minimum", type=int, default=0)
    parser.add_argument("--critical", action="store_true")
    parser.add_argument("--build-tools", default="36.0.0")
    prepare(parser.parse_args())
