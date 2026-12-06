# WALegacy

An unofficial, native **iOS 6** companion client for WhatsApp, written in Objective-C with Theos (iPhone 3GS/4/4S/5, iPod touch 4G, iPad; armv7 + arm64; 3.5" and 4" screens).
It links to your account like WhatsApp Web / "Linked devices" (scan a QR code with your phone) and keeps the classic iOS 6 look.

> **Unofficial.** WALegacy is not affiliated with, endorsed by or connected to WhatsApp LLC or Meta Platforms, Inc.
> WhatsApp is a trademark of its owners. Using unofficial apps may go against the WhatsApp Terms of Service and your
> account could be limited. **Use at your own risk.**

## Features
- Chats and groups, replies, reactions, polls (create and vote), photos, videos, voice notes, location, contacts
- Search inside a chat, starred messages, edit sent messages (15 min), quick reply from the in-app banner
- Statuses (photo / video, 3:4 frames), linked-device list
- Background notifications (VoIP keep-alive socket) + optional background service for jailbroken devices (`_daemon/`)
- iPad two-column setup, 8 interface languages that follow the iPhone language (en, it, es, fr, de, pt, ru, tr)
- Voice and video **calls ring but carry no audio** (WhatsApp's call media protocol is not implemented)

## Privacy
Messages and encryption keys stay on the device (Keychain + app Documents) and are only sent to WhatsApp's servers.
Nothing is sent to any other server. The "Connection log" (Settings) stays on the device unless you copy and share it.

## Website WALegacy from AndyOldTech/andygeeked
https://andygeeked.github.io/WALegacy/index.html 
<img width="853" height="663" alt="image" src="https://github.com/user-attachments/assets/084de75d-8c08-44e5-ab14-fc3e7c6c596e" />

   
## iOS 12 build (this fork)
This fork builds a 64-bit **iOS 12** IPA on GitHub: every push runs `.github/workflows/build-ios12.yml`
(Theos on Ubuntu, iOS 14.5 SDK, arm64 only, deployment target 12.0). Open the run under **Actions** and download the
artifact **WALegacy-iOS12** (the `.ipa` and the `.deb`). Install the IPA with TrollStore, AltStore, Sideloadly or any
other signer (the IPA carries a fake signature only), or the `.deb` on a jailbroken iOS 12 device.

## Install
Jailbroken iOS 6+ device. Install the `.deb` (or the IPA), open the app, tap "Agree and Continue" and scan the QR code from
WhatsApp on your phone: Settings → Linked devices → Link a device.

## Status
Poll votes, Reaction Works.

## License
WALegacy is released under the **GNU General Public License v3.0 or later** (see `LICENSE` and `NOTICE`). Modified versions must stay open source under the same licence and keep the copyright notice. Third-party components and their licenses are listed in
`THIRD_PARTY_LICENSES.md` and in the app (Settings → About and licenses). Read `DISCLAIMER.md` before using or redistributing it.

---
## Italiano (breve)
Client WhatsApp **non ufficiale** per iOS 6 (iPhone 3GS-5, iPod touch 4G, iPad) con aspetto classico. Si collega come dispositivo collegato
(QR dal telefono). Non è affiliato a WhatsApp o Meta: l'uso può violare i loro Termini e l'account potrebbe essere limitato.
Le chiamate suonano ma non hanno audio. I dati restano sul dispositivo e vanno solo ai server di WhatsApp.


## Contact
WALEGACY@proton.me · Website: see the `docs/` folder (GitHub Pages).

## Credits
Created by **AndyOldTech**. Interface design and artwork made with Figma. Developed with the assistance of **Claude**, an AI assistant by Anthropic, which helped design and write the code. Special thanks to **Gabriele N.**, who tested the app on his own iPhone 4S, and sincere thanks to everyone who is testing WALegacy and sharing feedback.
