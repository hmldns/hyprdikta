"""Test commit handling without connecting to a desktop or sending keystrokes."""
import os
import select
import unittest
from unittest.mock import patch

import bridge


class Controls(unittest.TestCase):
    def test_burst_keeps_stop_and_cancel_visible_to_select(self):
        reader, writer = os.pipe()
        self.addCleanup(os.close, writer)
        stream = self.enterContext(os.fdopen(reader, "r"))
        with patch("bridge.sys.stdin", stream):
            os.write(writer, b"check\nstop-only\nclear\n")
            for expected in ("check", "stop-only", "clear"):
                self.assertTrue(select.select([stream], [], [], 0)[0])
                self.assertEqual(bridge.read_command().strip(), expected)


class Delivery(unittest.TestCase):
    target = ("0x1", 42, "Alacritty")

    def setUp(self):
        self.focus = self.enterContext(patch("bridge.focus", return_value=self.target))
        self.executable = self.enterContext(patch("bridge.os.readlink", return_value="/usr/bin/alacritty"))
        self.run = self.enterContext(patch("bridge.sp.run"))

    def deliver(self, old, new):
        return bridge.deliver(self.target, "tty", None, old, new)

    def test_commit(self):
        self.assertEqual(self.deliver("Hello", "Hello café"), ("Hello café", False))
        self.assertEqual(self.run.call_args.kwargs["input"], " café".encode())
        self.assertEqual(self.deliver("Hello café", "Hello café"), ("Hello café", False))
        self.run.assert_called_once()

    def test_pause(self):
        for new in ["changed", "a\n", "a\r", "a\t", "a\x1b", "a\b"]:
            self.assertEqual(self.deliver("a", new), ("a", True))
        self.focus.return_value = ("0x2", 42, "Alacritty")
        self.assertEqual(self.deliver("a", "abc"), ("a", True))
        self.focus.return_value = self.target
        self.executable.return_value = "/usr/bin/editor"
        self.assertEqual(self.deliver("a", "abc"), ("a", True))
        self.run.assert_not_called()


    def test_held_suffix(self):
        with patch("bridge.send") as send:
            held = bridge.finish(self.target, "tty", None, "Hi", "Hi there", True)
            self.assertEqual(held, (self.target, " there"))
            self.run.assert_not_called()
            # A navigation result alone is stale by the time injection starts.
            self.focus.return_value = None
            with patch("bridge.go_back", return_value="here"):
                self.assertEqual(bridge.retry(held, True), held)
            send.assert_called_with("changed")
            self.run.assert_not_called()
            self.focus.return_value = self.target
            self.assertIsNone(bridge.retry(held, False))
            self.assertEqual(self.run.call_args.kwargs["input"], b" there")
            send.assert_called_with("sent")

    def test_flush_and_revision(self):
        with patch("bridge.send"):
            self.assertIsNone(bridge.finish(self.target, "tty", None, "Hi", "Hi!", False))
            self.assertEqual(self.run.call_args.kwargs["input"], b"!")
            self.assertIsNone(bridge.finish(self.target, "tty", None, "Hi", "Hey", False))
            self.run.assert_called_once()

    def test_missing_and_uncertain(self):
        held = (self.target, " new")
        with patch("bridge.send") as send, patch("bridge.go_back", return_value="closed"):
            self.assertEqual(bridge.retry(held, True), held)
            self.run.assert_not_called()
            self.run.side_effect = OSError
            self.assertIsNone(bridge.retry(held, False))
            self.assertEqual(send.call_args.args, ("uncertain",))
            self.run.assert_called_once()

    def live(self):
        window = dict(mapped=True, address="0x1", pid=42, stableId="original", **{"class": "Alacritty"})
        self.target = bridge.window_id(window)
        self.focus.return_value = self.target
        self.clients = self.enterContext(patch("bridge.sp.check_output", return_value=bridge.json.dumps([window])))
        self.events = self.enterContext(patch("bridge.send"))
        return bridge.LiveTerminal(self.target)

    def test_automatic_resume_only_committed_suffix(self):
        q = self.live()
        q.commit("Hi")
        self.focus.return_value = ("0x2", 42, "Alacritty", "other")
        q.commit("Hi there")
        q.commit("Hi there world")
        q.check()
        self.run.assert_called_once()
        self.focus.return_value = self.target
        q.check()
        q.check()
        self.assertEqual(q.sent, "Hi there world")
        self.assertIsNone(q.finish("Hi there world"))
        self.assertEqual([c.kwargs["input"] for c in self.run.call_args_list], [b"Hi", b" there world"])

    def test_waiting_after_stop_and_temporary_failure(self):
        q = self.live()
        self.focus.side_effect = OSError
        self.assertIs(q.finish("final"), q)
        self.assertEqual(q.location, "unavailable")
        self.focus.side_effect = None
        self.assertIsNone(q.resume("check"))
        self.events.assert_called_with("sent")
        self.run.assert_called_once()
        self.assertEqual(self.run.call_args.kwargs["input"], b"final")

    def test_hold_review_or_close_disarms(self):
        for action in ["review", "closed"]:
            q = self.live()
            self.focus.return_value = None
            self.assertIs(q.finish("final"), q)
            if action == "closed":
                self.clients.return_value = "[]"
            self.assertEqual(q.resume(action), (self.target, "final"))
            self.focus.return_value = self.target
            q.check()
            self.run.assert_not_called()

    def test_stop_only_and_uncertain_never_autoreplay(self):
        q = self.live()
        q.commit("one")
        q.manual = True
        self.assertEqual(q.finish("one two"), (self.target, " two"))
        self.run.assert_called_once()
        q = self.live()
        self.run.side_effect = OSError
        q.commit("one")
        q.check()
        self.assertIsNone(q.finish("one two"))
        self.assertEqual(self.events.call_args.args[0], "uncertain")
        self.assertEqual(self.run.call_count, 2)

    def test_no_retry_for_conflicts_or_replacement(self):
        q = self.live()
        q.commit("one")
        q.commit("two")
        q.check()
        self.assertTrue(q.manual)
        self.run.assert_called_once()
        q = self.live()
        self.focus.return_value = (*self.target[:3], "replacement")
        self.clients.return_value = "[]"
        q.commit("test")
        self.assertEqual(q.location, "closed")
        self.run.assert_called_once()

    def test_background_prompt(self):
        from unittest.mock import Mock
        prompt = Mock()
        prompt.matches.return_value = True
        prompt.request.return_value = True
        self.focus.return_value = None
        self.assertEqual(bridge.deliver(self.target, "terminal", prompt, "", "Hi"), ("Hi", False))
        prompt.request.assert_called_once_with("push", "Hi")
        self.run.assert_not_called()


class Navigation(unittest.TestCase):
    window = dict(mapped=True, address="0xabc", pid=123, stableId="a", **{"class":"Alacritty"})

    def test_reused_identity(self):
        target = bridge.window_id(self.window)
        for changes in (dict(stableId="b"), dict(pid=124), dict(mapped=False)):
            with patch("bridge.sp.check_output", return_value=bridge.json.dumps([self.window | changes])), patch("bridge.sp.run") as run:
                self.assertEqual(bridge.go_back(target), "closed")
                run.assert_not_called()

    def test_navigation_only(self):
        target = bridge.window_id(self.window)
        with patch("bridge.sp.check_output", return_value=bridge.json.dumps([self.window])), patch("bridge.focus", side_effect=[None, target]), patch("bridge.sp.run") as run:
            self.assertEqual(bridge.go_back(target), "here")
            run.assert_called_once()
            self.assertEqual(run.call_args.args[0][:2], ["hyprctl", "dispatch"])
            self.assertIn("address:0xabc", run.call_args.args[0][2])


if __name__ == "__main__":
    unittest.main()
