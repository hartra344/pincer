# Pincer App Store submission material

Status: category, copyright, content rights, 13+ age ratings, privacy URL, GitHub support URL, description/keywords saved for both listings; App Privacy responses published on both records; demo review notes and no-sign-in settings saved for both apps. Free price schedules saved for both apps. Not submitted. Keep review contact details in App Store
Connect, not in this repository.

## Confirmed launch decisions

- Both apps are completely free; no Pincer subscriptions or in-app purchases.
- Version: 1.0, matching the current App Store version records.
- Review sign-in required: **No**. Leave username and password empty.
- Review access: built-in demo. No developer-provided backend or reviewer gateway.
- Privacy URL deployed, verified and saved on both: https://www.pincerchat.dev/privacy/
- Support URL saved on both: https://github.com/hartra344/pincer/issues
- Additional public help page deployed: https://www.pincerchat.dev/support/
- Marketing URL: https://pincerchat.dev/ (saved on both).
- Primary category: Productivity. Copyright: 2026 Travis Vu.
- Age rating: 13+ override, matching the owner-requested current ChatGPT US listing, with Apple regional equivalents.
- Content rights: necessary rights confirmed; owner states bundled artwork/assets are AI-generated.
- App Privacy published on both: Crash Data for App Functionality, not linked to identity, no tracking. Owner receives only Apple-provided crash reports; publication agreement accepted after explicit owner confirmation.
- Territories: all 175 countries; saved and verified for both listings.
- Manual release after approval: saved for both listings.
- Private review contact: saved in App Store Connect for both listings.
- iOS-on-Mac and Vision Pro: disabled; native Mac app retained.
- EU declaration: retain non-trader; owner confirmed open-source and noncommercial with no monetization intent.
- Public support: GitHub Issues approved by owner.

## Description

Pincer is a free, native OpenClaw client for Mac, iPhone and iPad. Keep your agents
and conversations organized, follow replies as they stream, inspect tool calls,
and review requests for your approval.

No developer-hosted backend. Your conversations do not pass through the Pincer
developer. Connect directly to an OpenClaw Gateway you control, with the AI models
and services you choose.

Try the built-in demo immediately—no account, credentials or gateway required.
Explore realistic sample conversations, agents, attachments and approval flows
before connecting your own gateway.

Features include organized conversations, search and bookmarks, file attachments,
rendered code and tool results, configurable notifications, dictation, Read Aloud,
and Shortcuts integration. Availability of live gateway features depends on your
gateway version, configuration and permissions.

Pincer is completely free, with no subscriptions or in-app purchases. For live
use, bring your own OpenClaw Gateway. Third-party hosting and AI providers may
charge separately under their own terms. Pincer supports Apple devices only.

## Keywords

OpenClaw,AI,agents,chat,gateway,assistant,tools,automation,native,privacy

## Review notes — both platforms

No sign-in, account or credentials are required for review. Pincer has no
developer-provided backend. Use its built-in on-device demo:

1. Launch the app and choose **Try the Demo** on the first welcome screen.
2. Open **Claw → Main** and send a message to see the simulated streaming reply.
3. Open the seeded conversations to inspect rendered messages, tools and images;
   try search, bookmarks and switching among the sample agents.
4. Open the seeded approval request from Forge and approve or deny it to observe
   the simulated outcome. These actions do not execute real commands.
5. Open Settings to inspect appearance, notifications, dictation, Read Aloud,
   privacy and support. Optional OS permissions can be declined.
6. On iPhone or iPad, open **Settings → Apple Health** to see how Pincer works
   with the Apple Health app; tap the demo gateway to reach its **This Device**
   page, where the **Apple Health** section has the two read-only opt-ins.

The demo is embedded in the binary and processes demo chat locally. It uses
synthetic data and simulated responses. It does not require a network gateway,
Tailscale, an AI subscription or pairing credentials. Some platform integrations,
including remote push delivery, require the user's own live gateway and optional
relay and are not represented as live services in the demo.

For regular live operation, users configure an OpenClaw Gateway that they own or
have access to. Pincer connects as an operator client. It never runs a gateway and does not
expose local camera, screen or shell execution. An optional, per-gateway
"device mode" (Gateway Settings > This Device) is off by default. If the user
turns it on, Pincer also connects to that same gateway as a node and declares only
the read-only data the user checks: location, device info and status (battery,
thermal, network), calendar events, contacts search, reminders, motion
(iPhone only) and Apple Health (iPhone/iPad): two separate opt-ins, daily
totals (`health.summary`) and full read-only Health data on request
(`pincer.health.query`). It never declares camera, screen, shell, files, photos
or any command that writes data, and never reads clinical records. The data goes only to the user's own gateway, and only
while Pincer is open and connected.
Remote management controls operate on that user-selected gateway. No additional
executable app code is downloaded to enable them.

Microphone and speech permissions support optional dictation. Photo/file access
supports chosen attachments. Camera access (iOS) only takes a photo the user chooses
to attach to a message. Location sharing is optional.

App Review note (device mode): it is off by default and nothing is requested
at launch. Each OS permission prompt (Location When In Use, Calendars, Contacts,
Reminders, Motion & Fitness, and on iPhone Apple Health) appears only when the
user checks the matching capability. Declining leaves that capability off. Apple
Health (iPhone/iPad) has two separate opt-ins, both off by default: daily totals
(`health.summary`) and full read-only Health data on request
(`pincer.health.query`). Each shows its own disclosure naming the Gateway's AI
provider before Apple's sheet, and Health is read only when the user's Gateway
asks; no writes, no clinical records. The Mac app has no HealthKit entitlement. Apple Health is
identified in the UI as its own **Settings → Apple Health** page (iPhone/iPad) and as the
**Apple Health** section of Gateway Settings > This Device. Reviewers can try it with the
built-in demo without a gateway. Pincer declares no background audio: Read Aloud plays only
while the app is open and stops when it is backgrounded. Background refresh and remote
notifications refresh gateway state.
The Mac app is sandboxed with outgoing network and user-selected file access.

## Still needed before copying to App Store Connect

- Verify these steps against the final TestFlight builds on iPhone, iPad and Mac.
- Privacy/support pages are deployed and verified; privacy URL saved on both records. Privacy responses published on both after owner confirmed Apple’s accuracy/compliance/update agreement.
- Screenshots uploaded: 2 iPhone, 3 iPad, 3 Mac. Compare against final release candidate.
- Copyright, category, age-rating and content-rights answers are saved on both records.
- Free pricing, worldwide availability and manual release are saved for both listings.
- Private reviewer contact is saved in App Store Connect for both apps.
- Version 1.0 (52.1) is attached to both listings. Both passed Add for Review metadata validation and are draft submissions in Ready for Review; neither has been sent to Apple. No export-compliance prompt appeared. Complete AI-sharing consent and final-device validation before submission.
