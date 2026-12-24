"""What the release job in workflows/build.yml reads from the build and the history.

    release.py version IPA      prints the version that the app inside IPA reports
    release.py notes [RANGE]    prints notes made from the messages of the commits in RANGE,
                                by default those since the newest version's tag
"""

import plistlib
import re
import subprocess
import sys
import zipfile

# Attribution trailers belong to the history, not to the people reading a release.
TRAILER = re.compile(r"(co-authored-by|signed-off-by|claude-session):", re.IGNORECASE)

# A list item starts a line of its own; any other line carries on the paragraph or item above it.
# A "+" isn't taken for a bullet, since prose about the + button can wrap to put it first on a line.
ITEM = re.compile(r"([-*]|\d+[.)])\s")

# In this code a bare @word is a Swift attribute, but in a release GitHub reads it as a mention of
# whoever holds that name, so it's set as code. The look-behind leaves e-mail addresses alone.
MENTION = re.compile(r"(?<![\w@])@(\w+)")


# Commits that change nothing in the app, by how their subjects begin: they stay in the history, but
# someone installing a release has no use for them.
UNSEEN = re.compile(r"(tests|decisions|ci):", re.IGNORECASE)

# Asks GitHub not to build a commit, and says nothing to a reader.
SKIP = re.compile(r"\s*\[(skip ci|ci skip)\]", re.IGNORECASE)


def version(ipa):
    """Reads the version from the IPA being published, so a release can't be named for another."""
    with zipfile.ZipFile(ipa) as archive:
        info = plistlib.loads(archive.read("Payload/Quire.app/Info.plist"))
    found = str(info.get("CFBundleShortVersionString", ""))
    # The version becomes the tag's name, so anything but plain numbers stops the release.
    if not re.fullmatch(r"\d+(\.\d+)*", found):
        sys.exit(f"The app reports no usable version: {found!r}")
    return found


def project_version(commit):
    """The version project.yml gives at a commit, or None where it gives none."""
    shown = subprocess.run(["git", "show", f"{commit}:project.yml"], capture_output=True, text=True)
    found = re.search(r'^\s*MARKETING_VERSION:\s*"?(\d[\d.]*)', shown.stdout, re.MULTILINE)
    return found.group(1) if found else None


def since_last_release():
    """The commits after the newest version's tag.

    Before any version has a tag, it's the commits since project.yml last gave another version, so a
    first release's notes still say what that version changed rather than only what came last.
    """
    last = subprocess.run(
        ["git", "describe", "--tags", "--abbrev=0", "--match", "v[0-9]*"],
        capture_output=True,
        text=True,
    )
    if last.returncode == 0:
        return f"{last.stdout.strip()}..HEAD"
    current = project_version("HEAD")
    if current is None:
        return "HEAD^!"
    changes = subprocess.run(
        ["git", "log", "--format=%H", "HEAD", "--", "project.yml"],
        capture_output=True,
        text=True,
        check=True,
    ).stdout.split()
    for commit in changes:
        if project_version(commit) != current:
            return f"{commit}..HEAD"
    return "HEAD"


def blocks(body):
    """Splits a message into its paragraphs and lists, each as a list of lines.

    Commit messages are wrapped at about 72 columns, and GitHub breaks a release's lines wherever the
    text does, which on a phone leaves every paragraph ragged. So each wrapped line is joined to the
    paragraph or list item it carries on.
    """
    found, lines = [], []
    for line in body.splitlines():
        line = line.strip()
        if TRAILER.match(line):
            continue
        if not line:
            if lines:
                found.append(lines)
                lines = []
        elif lines and not ITEM.match(line):
            lines[-1] += " " + line
        else:
            lines.append(line)
    if lines:
        found.append(lines)
    return found


def literal(line):
    """Keeps GitHub from taking prose for a mention or for HTML. Code spans are left as they are."""
    parts = line.split("`")
    for i in range(0, len(parts), 2):
        parts[i] = MENTION.sub(r"`@\1`", parts[i].replace("<", "&lt;"))
    return "`".join(parts)


def notes(commits):
    """One section per commit that changes the app, oldest first: its subject as a heading, then its
    message."""
    log = subprocess.run(
        ["git", "log", "--reverse", "--format=%x1e%s%n%n%b", commits],
        capture_output=True,
        text=True,
        check=True,
    ).stdout
    sections = []
    for record in log.split("\x1e")[1:]:
        subject, _, body = record.partition("\n")
        if UNSEEN.match(subject):
            continue
        sections.append("### " + literal(SKIP.sub("", subject).strip()))
        sections += ["\n".join(literal(line) for line in block) for block in blocks(body)]
    return "\n\n".join(sections)


def main(args):
    if len(args) == 2 and args[0] == "version":
        print(version(args[1]))
    elif 1 <= len(args) <= 2 and args[0] == "notes":
        commits = args[1] if len(args) == 2 else since_last_release()
        # Said in the job's log, so a release whose notes start in the wrong place can be traced.
        print(f"Notes from {commits}", file=sys.stderr)
        print(notes(commits))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
