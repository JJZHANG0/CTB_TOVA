import subprocess
import unittest
from unittest.mock import Mock, patch

import serve_phone


class PhoneServiceTests(unittest.TestCase):
    def test_address_must_be_on_private_lan_interface(self):
        for value, expected in (("192.168.110.30", "192.168.110.30"), ("10.4.5.6", "10.4.5.6"),
                                ("172.16.4.5", "172.16.4.5"), ("172.32.1.2", None),
                                ("169.254.0.1", None), ("127.0.0.1", None), ("0.0.0.0", None), ("", None)):
            with self.subTest(value=value), patch.object(serve_phone.subprocess, "run",
                    return_value=subprocess.CompletedProcess([], 0, stdout=value)) as getaddr:
                self.assertEqual(serve_phone.lan_address("en1"), expected)
                self.assertEqual(getaddr.call_args.args[0], ["/usr/sbin/ipconfig", "getifaddr", "en1"])

    def test_rebinds_after_dhcp_and_stops_while_disconnected(self):
        # Drive the unchanged address, address change, Wi-Fi loss and reconnect paths.
        addresses = ["192.168.110.19", "192.168.110.19", "192.168.110.30", None, "10.0.1.9"]
        stopping = Mock()
        stopping.is_set.side_effect = [False] * len(addresses) + [True]
        children = [Mock() for _ in range(3)]
        for child in children:
            child.poll.return_value = None
        with patch.object(serve_phone.threading, "Event", return_value=stopping), \
             patch.object(serve_phone.signal, "signal"), patch.object(serve_phone.sys, "argv", ["serve_phone.py"]), \
             patch.object(serve_phone, "lan_address", side_effect=addresses), \
             patch.object(serve_phone.subprocess, "Popen", side_effect=children) as popen:
            serve_phone.main()
        commands = [call.args[0] for call in popen.call_args_list]
        self.assertEqual([command[command.index("--host") + 1] for command in commands],
                         ["192.168.110.19", "192.168.110.30", "10.0.1.9"])
        for child in children:
            child.terminate.assert_called_once()
            child.wait.assert_called_once()
