"""Validate platform build orchestration without SDKs or native compilation."""
from pathlib import Path
import unittest
from unittest import mock

from tools import build_tinyasr as builder


class TinyAsrBuildTest(unittest.TestCase):
    def test_universal_build_checks_both_architectures_with_lipo_input_first(self):
        with mock.patch('sys.argv', ['build_tinyasr', '--macos-universal']), \
             mock.patch.object(builder.sys, 'platform', 'darwin'), \
             mock.patch.object(builder.subprocess, 'run') as run, \
             mock.patch.object(Path, 'mkdir'):
            builder.main()
        commands = [call.args[0] for call in run.call_args_list]
        self.assertEqual(len(commands), 4)
        self.assertEqual(commands[0][-2:], ['--target', 'x86_64-apple-darwin'])
        self.assertEqual(commands[1][-2:], ['--target', 'aarch64-apple-darwin'])
        self.assertEqual(commands[2][:2], ['lipo', '-create'])
        self.assertEqual(commands[3][0], 'lipo')
        self.assertTrue(commands[3][1].endswith('libtinyasr.dylib'))
        self.assertEqual(commands[3][2:], ['-verify_arch', 'x86_64', 'arm64'])

    def test_android_refuses_build_outside_github_actions(self):
        with mock.patch('sys.argv', ['build_tinyasr', '--android']), \
             mock.patch.dict(builder.os.environ, {'GITHUB_ACTIONS': 'false'}), \
             mock.patch.object(builder.subprocess, 'run') as run:
            with self.assertRaisesRegex(RuntimeError, 'only in GitHub Actions'):
                builder.main()
            run.assert_not_called()


if __name__ == '__main__':
    unittest.main()
