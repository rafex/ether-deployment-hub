#!/usr/bin/env python3
"""Validate coordinates and required Maven files in a source candidate ZIP."""

import pathlib
import stat
import sys
import zipfile
from xml.etree import ElementTree


def fail(message: str) -> None:
    raise SystemExit(f"Invalid Central candidate: {message}")


def main() -> None:
    if len(sys.argv) not in (5, 6):
        raise SystemExit("Usage: validate-central-candidate.py <bundle.zip> <group-id> <artifact-id> <version> [packaging]")
    bundle, group_id, artifact_id, version = sys.argv[1:5]
    packaging = sys.argv[5] if len(sys.argv) == 6 else "jar"
    expected_dir = f"{group_id.replace('.', '/')}/{artifact_id}/{version}/"
    expected_pom = f"{expected_dir}{artifact_id}-{version}.pom"
    required = {expected_pom}
    if packaging != "pom":
        required.update({
            f"{expected_dir}{artifact_id}-{version}.jar",
            f"{expected_dir}{artifact_id}-{version}-sources.jar",
            f"{expected_dir}{artifact_id}-{version}-javadoc.jar",
        })

    try:
        with zipfile.ZipFile(bundle) as archive:
            names: set[str] = set()
            for item in archive.infolist():
                path = pathlib.PurePosixPath(item.filename)
                mode = item.external_attr >> 16
                if path.is_absolute() or ".." in path.parts or not path.parts:
                    fail(f"unsafe path {item.filename!r}")
                if stat.S_ISLNK(mode):
                    fail(f"symbolic link {item.filename!r}")
                if item.filename in names:
                    fail(f"duplicate path {item.filename!r}")
                names.add(item.filename)
            missing = sorted(required - names)
            if missing:
                fail(f"required Maven files are missing: {', '.join(missing)}")
            root = ElementTree.fromstring(archive.read(expected_pom))
            def direct_text(name: str) -> str | None:
                return next((item.text for item in root if item.tag.rsplit("}", 1)[-1] == name), None)
            actual = (direct_text("groupId"), direct_text("artifactId"), direct_text("version"))
            expected = (group_id, artifact_id, version)
            if actual != expected:
                fail(f"POM coordinates {actual} do not match {expected}")
            actual_packaging = next((item.text for item in root if item.tag.rsplit("}", 1)[-1] == "packaging"), "jar")
            if actual_packaging != packaging:
                fail(f"POM packaging {actual_packaging} does not match {packaging}")
            for metadata in ("name", "description", "url", "licenses", "developers", "scm"):
                if not any(item.tag.rsplit("}", 1)[-1] == metadata for item in root):
                    fail(f"POM is missing required Central metadata: {metadata}")
    except (OSError, zipfile.BadZipFile, ElementTree.ParseError) as error:
        fail(str(error))


if __name__ == "__main__":
    main()
