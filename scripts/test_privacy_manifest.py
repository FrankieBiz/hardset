"""Privacy manifest XML and plist validation gate.

Hardset/PrivacyInfo.xcprivacy must remain well-formed XML (for example, no `--` inside
`<!-- ... -->` comments), load as a valid Apple plist dictionary, and carry non-empty
privacy declarations.
"""

from pathlib import Path
import plistlib
import tempfile
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "Hardset/PrivacyInfo.xcprivacy"


def validate_privacy_manifest(path: Path) -> dict:
    """Parse a privacy manifest with strict XML and plist parsers and validate declarations."""
    tree = ET.parse(path)
    xml_root = tree.getroot()
    if xml_root.tag != "plist":
        raise ValueError(f"Expected <plist> root element, got <{xml_root.tag}>")
    if xml_root.find("dict") is None:
        raise ValueError("Privacy manifest <plist> must contain a top-level <dict>")

    with path.open("rb") as handle:
        manifest = plistlib.load(handle)

    if not isinstance(manifest, dict) or not manifest:
        raise ValueError("Privacy manifest must load as a non-empty plist dictionary")

    required_keys = (
        "NSPrivacyTracking",
        "NSPrivacyTrackingDomains",
        "NSPrivacyCollectedDataTypes",
        "NSPrivacyAccessedAPITypes",
    )
    missing = [key for key in required_keys if key not in manifest]
    if missing:
        raise ValueError(f"Missing required privacy manifest keys: {', '.join(missing)}")

    if not isinstance(manifest["NSPrivacyTracking"], bool):
        raise ValueError("NSPrivacyTracking must be a boolean")

    tracking_domains = manifest["NSPrivacyTrackingDomains"]
    if not isinstance(tracking_domains, list) or not all(
        isinstance(domain, str) and domain.strip() for domain in tracking_domains
    ):
        raise ValueError("NSPrivacyTrackingDomains must be a list of non-empty strings")

    collected = manifest["NSPrivacyCollectedDataTypes"]
    if not isinstance(collected, list) or not all(isinstance(item, dict) for item in collected):
        raise ValueError("NSPrivacyCollectedDataTypes must be a list of dictionaries")

    accessed_apis = manifest["NSPrivacyAccessedAPITypes"]
    if not isinstance(accessed_apis, list) or not accessed_apis:
        raise ValueError("NSPrivacyAccessedAPITypes must be a non-empty list")

    for index, entry in enumerate(accessed_apis):
        if not isinstance(entry, dict):
            raise ValueError(f"NSPrivacyAccessedAPITypes[{index}] must be a dictionary")
        api_type = entry.get("NSPrivacyAccessedAPIType")
        if not isinstance(api_type, str) or not api_type.strip():
            raise ValueError(f"NSPrivacyAccessedAPITypes[{index}] must declare NSPrivacyAccessedAPIType")
        reasons = entry.get("NSPrivacyAccessedAPITypeReasons")
        if not isinstance(reasons, list) or not reasons or not all(
            isinstance(reason, str) and reason.strip() for reason in reasons
        ):
            raise ValueError(
                f"NSPrivacyAccessedAPITypes[{index}] ({api_type}) must declare non-empty reasons"
            )

    return manifest


class PrivacyManifestTests(unittest.TestCase):
    def write_temp_manifest(self, content: str) -> Path:
        temp_dir = tempfile.TemporaryDirectory()
        self.addCleanup(temp_dir.cleanup)
        path = Path(temp_dir.name) / "PrivacyInfo.xcprivacy"
        path.write_text(content, encoding="utf-8")
        return path

    def test_repo_manifest_is_valid_xml_and_non_empty_plist(self):
        manifest = validate_privacy_manifest(MANIFEST)
        self.assertIs(manifest["NSPrivacyTracking"], False)
        api_types = {
            entry["NSPrivacyAccessedAPIType"]: entry["NSPrivacyAccessedAPITypeReasons"]
            for entry in manifest["NSPrivacyAccessedAPITypes"]
        }
        self.assertIn("NSPrivacyAccessedAPICategoryUserDefaults", api_types)
        self.assertIn("NSPrivacyAccessedAPICategoryFileTimestamp", api_types)

    def test_double_hyphen_inside_xml_comment_is_rejected(self):
        broken = MANIFEST.read_text(encoding="utf-8").replace(
            "<dict>", "<dict>\n\t<!-- invalid -- comment -->", 1
        )
        path = self.write_temp_manifest(broken)
        with self.assertRaises(ET.ParseError):
            validate_privacy_manifest(path)

    def test_empty_plist_dictionary_is_rejected(self):
        path = self.write_temp_manifest(
            '<?xml version="1.0" encoding="UTF-8"?>\n'
            '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
            '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
            '<plist version="1.0">\n<dict/>\n</plist>\n'
        )
        with self.assertRaises(ValueError):
            validate_privacy_manifest(path)

    def test_empty_accessed_api_types_is_rejected(self):
        payload = {
            "NSPrivacyTracking": False,
            "NSPrivacyTrackingDomains": [],
            "NSPrivacyCollectedDataTypes": [],
            "NSPrivacyAccessedAPITypes": [],
        }
        path = self.write_temp_manifest(plistlib.dumps(payload).decode("utf-8"))
        with self.assertRaises(ValueError):
            validate_privacy_manifest(path)

    def test_missing_api_reason_is_rejected(self):
        payload = {
            "NSPrivacyTracking": False,
            "NSPrivacyTrackingDomains": [],
            "NSPrivacyCollectedDataTypes": [],
            "NSPrivacyAccessedAPITypes": [
                {
                    "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
                    "NSPrivacyAccessedAPITypeReasons": [],
                }
            ],
        }
        path = self.write_temp_manifest(plistlib.dumps(payload).decode("utf-8"))
        with self.assertRaises(ValueError):
            validate_privacy_manifest(path)


if __name__ == "__main__":
    unittest.main()
