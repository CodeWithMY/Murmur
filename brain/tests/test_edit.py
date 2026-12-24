import unittest

from test_cleanup import client, reply

from murmur.claude import ClaudeFailed
from murmur.edit import edit


class EditTests(unittest.IsolatedAsyncioTestCase):
    async def test_sends_the_selection_and_instruction(self):
        fake = client(return_value=reply("See you Friday."))
        text = await edit(fake, "See you Thursday.", "um Friday", "Mail", ["Tapetide"])
        self.assertEqual(text, "See you Friday.")
        self.assertEqual(
            fake.messages.create.call_args.kwargs["messages"][0]["content"],
            "<app>Mail</app>\n<selection>\nSee you Thursday.\n</selection>\n"
            "<dictionary>\nTapetide\n</dictionary>\n"
            "<instruction>\num Friday\n</instruction>\n"
            "Any name or term in the instruction that sounds like a <dictionary> entry is that entry.",
        )

    async def test_keeps_the_space_around_the_selection(self):
        fake = client(return_value=reply("return 2"))
        self.assertEqual(await edit(fake, "    return 1\n", "two", "Xcode"), "    return 2\n")

    async def test_claude_never_sees_or_loses_the_indentation(self):
        fake = client(return_value=reply("if b:\n    c()\n\nd()"))
        for indent in ("        ", "\t"):
            with self.subTest(indent):
                code = f"{indent}if a:\n{indent}    c()\n\n{indent}d()\n"
                self.assertEqual(await edit(fake, code, "b", "Xcode"), code.replace("a", "b"))
                sent = fake.messages.create.call_args.kwargs["messages"][0]["content"]
                self.assertIn("<selection>\nif a:\n    c()\n\nd()\n</selection>", sent)

    async def test_leaves_a_selection_that_starts_mid_line_alone(self):
        code = "if a:\n        c()\n    d()"
        fake = client(return_value=reply(code))
        self.assertEqual(await edit(fake, code, "nothing", "Xcode"), code)

    async def test_may_be_much_longer_than_the_selection(self):
        fake = client(return_value=reply("word " * 200))
        self.assertGreater(len(await edit(fake, "Hi", "write an email", "Mail")), 900)

    async def test_explains_when_nothing_should_change(self):
        cases = {
            "That didn't sound like an edit": reply("NO_EDIT"),
            "Claude couldn't make that edit": reply("Half", "max_tokens"),
        }
        for message, answer in cases.items():
            with self.subTest(message), self.assertRaises(ClaudeFailed) as caught:
                await edit(client(return_value=answer), "Hello", "hmm", "Slack")
            self.assertEqual(str(caught.exception), message)
