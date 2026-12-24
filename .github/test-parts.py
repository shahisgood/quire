"""Which tests run, split into parts that go side by side, each on a phone of its own.

Every push runs the few that say whether Quire works. The long hunts, at random and over and over,
run when the workflow is started by hand: a free Mac can take a quarter of an hour to come by, and
there's no sense waiting for five of them after each change.

usage: test-parts.py push|workflow_dispatch
"""
import json
import sys


def only(*tests):
    return " ".join("-only-testing:" + t for t in tests)


LEAVING = "QuireUITests/LeavingTests/"

parts = [
    ("logic-box-and-selection", "iPhone 11", only("QuireTests", "QuireUITests/BoxTests", "QuireUITests/SelectionTests")),
    ("long-chats-and-looks", "iPhone 17 Pro", only("QuireUITests/LongChatTests", "QuireUITests/LookTests", LEAVING + "testCircleSoonAfterOpening")),
]
if sys.argv[1] != "push":
    parts += [
        ("leaving", "iPhone 11", only(LEAVING + "testInAndOutOverAndOver", LEAVING + "testSwipeSoonAfterOpening")),
        ("leaving-at-random", "iPhone 11", only(LEAVING + "testTouchesWhileLeaving", LEAVING + "testLeavingWithTheKeyboard", LEAVING + "testThumbsAtRandom")),
        ("leaving-more", "iPhone 11", only(LEAVING + "testMoreThumbsAtRandom", LEAVING + "testThumbsWhileTheScreenIsRead")),
    ]

print("parts=" + json.dumps([{"part": p, "phone": phone, "only": tests} for p, phone, tests in parts]))
