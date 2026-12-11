import importlib.util
import tempfile
from unittest.mock import patch
from io import BytesIO
import json
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location('updater', Path(__file__).resolve().parents[1] / 'descriptor-updater.py')
updater = importlib.util.module_from_spec(spec)
spec.loader.exec_module(updater)


class BaseUpdaterTests(unittest.TestCase):
    def check_update(self, base, tags, expected):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'image.yaml'
            path.write_text(f'from: "{base}"\nname: unchanged\n')
            seen = []
            def fetch(image):
                seen.append(image)
                return tags
            updater.update_image_version(path, fetch)
            self.assertEqual(path.read_text(), f'from: "{expected}"\nname: unchanged\n')
            self.assertEqual(seen, [base.rsplit(':', 1)[0]])

    def test_timestamp_alias_updates(self):
        self.check_update('redhat/ubi10-minimal:100', ['latest', 'sha256-abc', '101-source', '101'], 'redhat/ubi10-minimal:101')

    def test_preserves_major_and_repository(self):
        self.check_update('redhat/ubi9-minimal:9.9-100', ['10.3-999', '9.9-101'], 'redhat/ubi9-minimal:9.9-101')

    def test_redhat_registry_updates(self):
        self.check_update('registry.access.redhat.com/ubi10/ubi-minimal:10.3-100', ['10.3-101'], 'registry.access.redhat.com/ubi10/ubi-minimal:10.3-101')

    def test_never_downgrades(self):
        self.check_update('redhat/ubi10-minimal:200', ['10.3-100'], 'redhat/ubi10-minimal:200')

    def test_equivalent_alias_does_not_rewrite(self):
        self.check_update('redhat/ubi10-minimal:200', ['10.3-200'], 'redhat/ubi10-minimal:200')

    def test_follows_dockerhub_pagination(self):
        pages = [
            {'results': [{'name': 'latest'}], 'next': 'https://hub.docker.com/page2'},
            {'results': [{'name': '101'}], 'next': None},
        ]
        responses = [BytesIO(json.dumps(page).encode()) for page in pages]
        with patch.object(updater, 'urlopen', side_effect=responses) as fetch:
            self.assertEqual(updater.get_tags('redhat/ubi10-minimal'), ['latest', '101'])
            self.assertEqual(fetch.call_count, 2)

    def test_redhat_registry_endpoint(self):
        response = BytesIO(json.dumps({'tags': ['10.3-101']}).encode())
        with patch.object(updater, 'urlopen', return_value=response) as fetch:
            self.assertEqual(updater.get_tags('registry.access.redhat.com/ubi10/ubi-minimal'), ['10.3-101'])
            fetch.assert_called_once_with('https://registry.access.redhat.com/v2/ubi10/ubi-minimal/tags/list', timeout=60)

    def test_rejects_unusable_registry_response(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'image.yaml'
            path.write_text('from: "redhat/ubi10-minimal:100"\n')
            with self.assertRaises(ValueError):
                updater.update_image_version(path, lambda _: ['latest', 'sha256-abc', '100-source'])


if __name__ == '__main__':
    unittest.main()
