"""Tells the tests to keep pictures of what went wrong and not a film of everything.

A Mac on GitHub draws a simulated iPhone without much of a graphics card, and filming it as well
left Quire a handful of frames a second: touches a moment apart arrived together, and a swipe was
over before it was seen to move.

usage: lighter-tests.py file.xctestrun
"""
import plistlib
import sys

path = sys.argv[1]
with open(path, "rb") as f:
    run = plistlib.load(f)


def lighten(target):
    target["PreferredScreenCaptureFormat"] = "screenshots"
    target["SystemAttachmentLifetime"] = "keepNever"


if "TestConfigurations" in run:
    for configuration in run["TestConfigurations"]:
        for target in configuration["TestTargets"]:
            lighten(target)
else:
    for name, target in run.items():
        if not name.startswith("__"):
            lighten(target)

with open(path, "wb") as f:
    plistlib.dump(run, f)
print("no film")
