<p align="center"><img src="Resources/PeekatIcon.png" width="120" alt="PeekatShot app icon"></p>

<h1 align="center">PeekatShot</h1>
<p align="center">Capture, pin, read and make more of what's on your screen.</p>
<p align="center"><strong>English</strong> · <a href="README.zh-CN.md">简体中文</a> · <a href="https://peekatshot.larrybiu.com">Website</a> · <a href="https://github.com/larryyssssssss/PeekatShot/releases">Releases</a></p>

PeekatShot is a native macOS screenshot tool that brings capture, annotation, pinned images, text recognition, translation, and AI questions together in one place. Supports macOS 14 or later and English and Simplified Chinese.

> Screenshots show PeekatShot in English on a Mac. The translation example uses a short Chinese source passage.

## Capture and annotate

![PeekatShot selection overlay and capture toolbar](docs/images/en/region.webp)

Select a region, window, or interface element and fine-tune the selection. Add shapes, text, arrows, highlights, and privacy redaction before copying or saving. Reuse the last selection during the current session, or drag the quick preview directly into another app.

![PeekatShot editor with a marked heading, arrow, and redacted sample address](docs/images/en/annotate.webp)

On a fresh install of the current build, press Control–Shift–4 to start capturing. You can change the shortcut in Settings → Shortcuts.

When saving an image, expand Export Options to set pixel dimensions or a file-size limit. Width and height stay linked by default. Unlock them to enter an exact size. Choose a 256 KB, 1 MB, or custom limit and check the result before saving.

For longer content, capture while scrolling and inspect the joins. Record a selected region as MP4 or GIF when a still image is not enough.

## Pin what matters

![Pinned image with a blue border and controls for selecting text, translating, and marking it up](docs/images/en/pin.webp)

Keep a screenshot, text note, or color card above other windows. Drag inside a corner to resize or just outside a corner to rotate. Hover over the pin for text selection, translation, annotation, and Close Pin.

## Read, translate, and ask

![Recognized text from the sample page displayed in the PeekatShot OCR editor](docs/images/en/ocr.webp)

- **OCR:** extract text from an image and review it alongside the original.
- **Translation:** use Apple on-device translation when supported languages are installed, or configure cloud providers. Look up individual words and hear pronunciation.
- **AI questions:** send a screenshot and a question to your selected provider, then continue the conversation with context.

<p><img src="docs/images/en/translate.webp" width="560" alt="Chinese sample text translated into English using Apple on-device translation"></p>

<p><img src="docs/images/en/ask-ai.webp" width="430" alt="AI question window with a capture attached and a prompt to select a model"></p>

Configured cloud translation may send source text to its providers. AI conversations send context and up to three recent images to the selected provider; Google lookup sends text when requested.

## Review and reuse

![Two separate captures arranged horizontally in the collage editor](docs/images/en/collage.webp)

Browse recent captures, import images, combine selected screenshots into a collage, and apply frames or watermarks. Optionally keep an editable project for later changes. Privacy redaction can detect potential sensitive information and lets you review or add regions yourself; **check the result before sharing**, as automatic detection can miss content.

![PeekatShot beautification studio with a dark frame applied to the sample capture](docs/images/en/beautify.webp)

An optional private mode avoids automatically saving captures to history and keeps AI sessions in memory while enabled. It does not control the clipboard, files you save or drag out, recordings, other apps, or cloud services.

## Get PeekatShot

Visit [Releases](https://github.com/larryyssssssss/PeekatShot/releases) for available macOS downloads. Screen Recording and Accessibility permissions are needed for relevant capture features. The app follows the system language initially; you can change it in settings.

## License and branding

Copyright © 2026 larryyssssssss

PeekatShot source code is licensed under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`). You may use, modify and redistribute it, including commercially. When distributing binaries, provide the corresponding source as required by the GPL. The software comes without warranty.

The PeekatShot name, logo and meerkat artwork are covered by the [brand policy](BRAND.md). Forks can use their own artwork. The menu bar drawing code remains under the GPL.

Releases through [v1.1.9](https://github.com/larryyssssssss/PeekatShot/blob/v1.1.9/LICENSE) retain their MIT license.
