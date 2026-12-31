"""AAPT format regressions, independent of Android SDK and real APKs."""
import unittest
from unittest import mock

from tools import verify_android_trial as audit


MANIFEST = '''E: manifest
  E: application
    A: android:usesCleartextTraffic(0x010104ec)=(type 0x12)0x0
    A: android:networkSecurityConfig(0x01010527)=@0x7f100002
'''
POLICY = '''E: network-security-config (line=4)
  E: base-config (line=5)
    A: cleartextTrafficPermitted=(type 0x12)0x0
  E: domain-config (line=6)
    A: cleartextTrafficPermitted=(type 0x12)0xffffffff
    E: domain (line=7)
      A: includeSubdomains=(type 0x12)0x0
      C: "127.0.0.1"
    E: domain (line=8)
      A: includeSubdomains=(type 0x12)0x0
      C: "localhost"
'''
RESOURCES = '''    spec resource 0x7f100002 app.moss.moss:xml/network_security_config: flags=0x00000000
    resource 0x7f100002 app.moss.moss:xml/network_security_config: t=0x03 d=0x00000007
    resource 0x7f100003 app.moss.moss:string/app_name: t=0x03 d=0x00000008
'''


class ApkAuditFormatTest(unittest.TestCase):
    def verify(self, policy=POLICY, resources=RESOURCES, path='res/xY.xml'):
        with mock.patch.object(audit, 'resource_table_string', return_value=path) as read:
            audit.verify_loopback_network_policy(MANIFEST, policy, resources, b'fixture', 'res/xY.xml')
            read.assert_called_once_with(b'fixture', 7)

    def test_spec_and_config_are_one_resource_and_text_domains_are_parsed(self):
        self.verify()
        records = audit.parse_named_xml_resources(RESOURCES, 'network_security_config')
        self.assertEqual(len(records), 1)
        self.assertEqual(records[0]['data_indices'], {7})

    def test_indented_config_value_resolves_but_unrelated_resource_cannot_leak(self):
        resources = '''spec resource 0x7f100002 app.moss.moss:xml/network_security_config: flags=0x0
resource 0x7f100002 app.moss.moss:xml/network_security_config:
  () (string8) "res/xY.xml"
resource 0x7f100003 app.moss.moss:string/name:
  () (string8) "res/wrong.xml"
'''
        records = audit.parse_named_xml_resources(resources, 'network_security_config')
        self.assertEqual(records[0]['paths'], {'res/xY.xml'})
        # Config data can also live on the following line.
        self.verify(resources=RESOURCES.replace(': t=0x03', ':\n  t=0x03'))

    def test_missing_wrong_or_ambiguous_mapping_fails(self):
        for resources, path in [
            (RESOURCES.replace('d=0x00000007', 'd=missing'), 'res/xY.xml'),
            (RESOURCES, 'res/wrong.xml'),
            (RESOURCES + 'resource 0x7f100002 app.moss.moss:xml/network_security_config: "res/other.xml"\n', 'res/xY.xml'),
        ]:
            with self.subTest(resources=resources, path=path), self.assertRaises(AssertionError):
                self.verify(resources=resources, path=path)

    def test_wildcard_extra_domain_or_global_cleartext_cannot_pass(self):
        bad = [
            POLICY.replace('C: "localhost"', 'C: "example.com"'),
            POLICY.replace('includeSubdomains=(type 0x12)0x0', 'includeSubdomains=(type 0x12)0xffffffff'),
            POLICY.replace('cleartextTrafficPermitted=(type 0x12)0x0\n', 'cleartextTrafficPermitted=(type 0x12)0xffffffff\n'),
        ]
        for policy in bad:
            with self.subTest(policy=policy), self.assertRaises(AssertionError):
                self.verify(policy=policy)

    def test_scoped_file_provider_resource_uses_same_aggregated_table(self):
        resources = RESOURCES.replace('network_security_config', 'moss_download_paths')
        with mock.patch.object(audit, 'resource_table_string', return_value='res/path.xml'):
            entry, binding = audit.resolve_video_paths_entry(
                '@0x7f100002', resources, b'fixture', ['res/path.xml'], ['res/path.xml'])
        self.assertEqual(entry, 'res/path.xml')
        self.assertIn('typed_id_global_string_pool', binding)


if __name__ == '__main__':
    unittest.main()
