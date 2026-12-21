import datetime
import unittest

from mac_profile import HOST, host_rights

TEAM = 'ABCDE12345'
GROUP = f'{TEAM}.{HOST}'


class MacProfileTest(unittest.TestCase):
    def setUp(self):
        self.rights = {
            'com.apple.application-identifier': GROUP,
            'com.apple.developer.team-identifier': TEAM,
            'com.apple.developer.system-extension.install': True,
            'com.apple.security.application-groups': [GROUP, 'unrelated'],
            'unrelated': True,
        }
        self.profile = {
            'TeamIdentifier': [TEAM],
            'Entitlements': self.rights,
            'ExpirationDate': datetime.datetime(2999, 1, 1),
        }

    def test_minimal(self):
        data = host_rights(self.profile, TEAM)
        self.assertNotIn('unrelated', data)
        self.assertEqual(data['com.apple.security.application-groups'], [GROUP])
        self.assertTrue(data['com.apple.developer.system-extension.install'])

    def test_entitlements(self):
        for bad in [
            {'com.apple.application-identifier': TEAM + '.*'},
            {'com.apple.developer.team-identifier': 'OtherTeam'},
            {'com.apple.security.application-groups': []},
            {'com.apple.developer.system-extension.install': False},
            {'get-task-allow': True}, {'com.apple.security.get-task-allow': True},
        ]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                host_rights(dict(self.profile, Entitlements={**self.rights, **bad}), TEAM)

    def test_team_and_expiry(self):
        with self.assertRaises(ValueError):
            host_rights(dict(self.profile, TeamIdentifier=[]), TEAM)
        with self.assertRaises(ValueError):
            host_rights(dict(self.profile, ExpirationDate=datetime.datetime(2019, 1, 1)), TEAM)


if __name__ == '__main__':
    unittest.main()
