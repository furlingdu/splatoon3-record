#!/usr/bin/env python3
"""Prepare ONNX Runtime 1.23.0 iOS pods from Microsoft's official packages.

Run after flutter pub get and before flutter build ios. The original Pod CDN
has an invalid TLS certificate; NuGet carries the same version's iOS framework.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import ssl
import subprocess
import time
import urllib.parse
import urllib.request
import zipfile


VERSION = "1.23.0"
COMMIT = "be835efc56aca19b8e810538ec93c8e150e0fc61"  # microsoft/onnxruntime v1.23.0
NUGET_URL = (
    "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/"
    "1.23.0/microsoft.ml.onnxruntime.1.23.0.nupkg"
)
NUGET_SHA256 = "cadbf21358de4b6002eddce08329465071271d52bb1483779f6f09670af281fc"
RAW_SOURCE = f"https://raw.githubusercontent.com/microsoft/onnxruntime/{COMMIT}/"
PODS = {"onnxruntime-c": "3/a/a", "onnxruntime-objc": "8/2/b"}
BEGIN = "  # BEGIN prepared ONNX Runtime iOS pods"
END = "  # END prepared ONNX Runtime iOS pods"


def download(url, destination, sha256=None):
    destination = Path(destination)
    if destination.is_file() and (
        sha256 is None or hashlib.sha256(destination.read_bytes()).hexdigest() == sha256
    ):
        return destination
    if urllib.parse.urlparse(url).scheme != "https":
        raise ValueError(f"Expected HTTPS source: {url}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary = destination.with_name(destination.name + ".download")
    for attempt in range(3):
        try:
            request = urllib.request.Request(url, headers={"User-Agent": "Splatoon3Record-build"})
            with urllib.request.urlopen(request, timeout=60, context=ssl.create_default_context()) as response:
                if urllib.parse.urlparse(response.url).scheme != "https":
                    raise ValueError(f"Refusing non-HTTPS redirect from {url}")
                with temporary.open("wb") as target:
                    shutil.copyfileobj(response, target)
            if sha256 and hashlib.sha256(temporary.read_bytes()).hexdigest() != sha256:
                raise ValueError(f"SHA-256 mismatch: {url}")
            temporary.replace(destination)
            return destination
        except Exception:
            temporary.unlink(missing_ok=True)
            if attempt == 2:
                raise
            time.sleep(2)


def source_files(spec):
    """Preserve the official wrapper and tests, including their exact file lists."""
    result = {"LICENSE"}
    for key in ("source_files", "public_header_files", "resources"):
        values = spec.get(key, [])
        result.update([values] if isinstance(values, str) else values)
    for child in spec.get("subspecs", []) + spec.get("testspecs", []):
        result.update(source_files(child))
    for name in result:
        if name != "LICENSE" and (not name.startswith("objectivec/") or ".." in Path(name).parts):
            raise ValueError(f"Unexpected upstream source path: {name}")
        if any(character in name for character in "*?{}"):
            raise ValueError(f"Expected explicit upstream source path: {name}")
    return result


def prepare_pods(output):
    output = Path(output)
    output.mkdir(parents=True, exist_ok=True)
    specs = {}
    for name, prefix in PODS.items():
        spec_file = download(
            f"https://cdn.cocoapods.org/Specs/{prefix}/{name}/{VERSION}/{name}.podspec.json",
            output / "downloads" / f"{name}.podspec.json",
        )
        spec = json.loads(spec_file.read_text(encoding="utf-8"))
        if spec.get("name") != name or spec.get("version") != VERSION:
            raise ValueError(f"Unexpected upstream podspec: {spec_file}")
        specs[name] = spec

    c_root = output / "onnxruntime-c"
    objc_root = output / "onnxruntime-objc"
    c_root.mkdir(parents=True, exist_ok=True)
    objc_root.mkdir(parents=True, exist_ok=True)
    package = download(NUGET_URL, output / "downloads" / "onnxruntime.nupkg", NUGET_SHA256)
    with zipfile.ZipFile(package) as archive:
        framework_bytes = archive.read("runtimes/ios/native/onnxruntime.xcframework.zip")
        (c_root / "LICENSE").write_bytes(archive.read("LICENSE"))
    framework_zip = output / "downloads" / "onnxruntime.xcframework.zip"
    framework_zip.write_bytes(framework_bytes)
    with zipfile.ZipFile(io.BytesIO(framework_bytes)) as archive:
        prefix = "onnxruntime.xcframework/ios-arm64/onnxruntime.framework/"
        info = plistlib.loads(archive.read(prefix + "Info.plist"))
        if info.get("CFBundleShortVersionString") != VERSION or info.get("MinimumOSVersion") != "15.1":
            raise ValueError("Unexpected iOS framework version or deployment target")
        headers = c_root / "Headers"
        headers.mkdir(exist_ok=True)
        for entry in archive.infolist():
            if entry.filename.startswith(prefix + "Headers/") and entry.filename.endswith(".h"):
                (headers / Path(entry.filename).name).write_bytes(archive.read(entry))
    # ditto preserves the Mac Catalyst framework's Versions/Current and header
    # symlinks. zipfile.extractall would turn these into ordinary text files.
    subprocess.run(["ditto", "-x", "-k", str(framework_zip), str(c_root)], check=True)

    def fetch_source(name):
        download(RAW_SOURCE + name, objc_root / name)

    with ThreadPoolExecutor(max_workers=6) as pool:
        list(pool.map(fetch_source, sorted(source_files(specs["onnxruntime-objc"]))))
    for name, spec in specs.items():
        # Explicit :path pods never download spec.source. Retain all upstream
        # compiler, header, subspec, module, and dependency settings unchanged.
        (output / name / f"{name}.podspec.json").write_text(
            json.dumps(spec, indent=2) + "\n", encoding="utf-8"
        )
    print(f"Prepared ONNX Runtime {VERSION} iOS pods in {output}")


def package_root(project):
    config = project / ".dart_tool" / "package_config.json"
    packages = json.loads(config.read_text(encoding="utf-8"))["packages"]
    item = next(item for item in packages if item["name"] == "onnxruntime_v2")
    uri = urllib.parse.urljoin(config.resolve().as_uri(), item["rootUri"])
    return Path(urllib.request.url2pathname(urllib.parse.urlparse(uri).path))


def patch_plugin(project):
    spec = package_root(project) / "ios" / "onnxruntime_v2.podspec"
    content = spec.read_text(encoding="utf-8")
    if not re.search(r"\.dependency\s+['\"]onnxruntime-objc['\"]\s*,\s*['\"]1\.23\.0['\"]", content):
        raise ValueError("Expected onnxruntime_v2 to depend on onnxruntime-objc 1.23.0")
    content, count = re.subn(
        r"(\.platform\s*=\s*:ios,\s*)['\"](?:11\.0|15\.1)['\"]",
        r"\g<1>'15.1'", content,
    )
    if count != 1:
        raise ValueError(f"Expected one iOS platform declaration in {spec}")
    spec.write_text(content, encoding="utf-8")
    print(f"Aligned {spec} with iOS 15.1")


def patch_podfile(project, output, flutter_root):
    path = project / "ios" / "Podfile"
    if path.exists():
        content = path.read_text(encoding="utf-8")
    else:
        if not flutter_root:
            raise ValueError("FLUTTER_ROOT or --flutter-root is required to create ios/Podfile")
        template = Path(flutter_root) / "packages/flutter_tools/templates/cocoapods/Podfile-ios"
        content = template.read_text(encoding="utf-8")
    content, count = re.subn(
        r"(?m)^\s*#?\s*platform\s+:ios,\s*['\"][\d.]+['\"]\s*$",
        "platform :ios, '15.1'", content, count=1,
    )
    if count == 0:
        content = "platform :ios, '15.1'\n\n" + content
    content = re.sub(re.escape(BEGIN) + r".*?" + re.escape(END) + r"\n?", "", content, flags=re.S)
    declarations = []
    for name in PODS:
        if re.search(r"(?m)^\s*pod\s+['\"]" + re.escape(name) + r"['\"]", content):
            raise ValueError(f"Podfile already declares {name}; refusing to add a conflicting source")
        relative = Path(os.path.relpath(output / name, path.parent)).as_posix()
        escaped = relative.replace("\\", "\\\\").replace("'", "\\'")
        declarations.append(f"  pod '{name}', :path => '{escaped}'")
    block = "\n".join([BEGIN, *declarations, END]) + "\n"
    content, count = re.subn(
        r"(?m)^(target[ \t]+['\"]Runner['\"][ \t]+do)[ \t]*(?:\n|$)",
        lambda match: match[1] + "\n" + block, content, count=1,
    )
    if count != 1:
        raise ValueError(f"Expected target 'Runner' do in {path}")
    path.write_text(content, encoding="utf-8")
    print(f"Configured local ONNX Runtime pods in {path}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--output-dir", type=Path)
    parser.add_argument("--flutter-root", default=os.environ.get("FLUTTER_ROOT"))
    args = parser.parse_args()
    project = args.project_root.resolve()
    output = (args.output_dir or project / "build/apple-onnxruntime" / VERSION).resolve()
    prepare_pods(output)
    patch_plugin(project)
    patch_podfile(project, output, args.flutter_root)


if __name__ == "__main__":
    main()
