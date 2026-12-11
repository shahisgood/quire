# Geist Serif styles, made from the Regular

Vercel has released Geist Serif in one style, Regular. These six files are made from it by
`derive_serif.py`: Medium, SemiBold and Bold are the outlines thickened more across than up, so the
hairlines stay fine, and the italics are those slanted 10°. They're a proposal, kept here so they
aren't lost; nothing in the app uses them, and the build doesn't see this folder.

To make them again: `python3 -I derive_serif.py ../../Quire/Resources/Fonts/GeistSerif-Regular.ttf .`
(needs fontTools). Geist is under the SIL Open Font License 1.1 (`Quire/Resources/Fonts/Geist-OFL.txt`).
