# VYBE development log

**Living project record v1 — December 1, 2026**  
Repository: [azarel444/VYBE](https://github.com/azarel444/VYBE)  
Active APK branch: `vybe/phone-hosted-direct-20261127`, not stale default main.  
Snapshot: [build #944](https://github.com/azarel444/VYBE/actions/runs/46697545784), CI success, [c1be3c957](https://github.com/azarel444/VYBE/commit/c1be3c957f5c090e2ddded0b4ad184ea65952009).

## Read this first

This is a decision and test record, not a marketing changelog. Read before making architectural changes or modifying established features. Companion [commit index](VYBE_COMMIT_INDEX.md) records all 1,209 commits reachable from the active branch at this snapshot, including merged history. [Build index](VYBE_BUILD_INDEX.md) records 953 visible GitHub Actions runs across branches. These indexes are snapshots, not live listings.

Evidence labels: **USER TEST** = user-reported behavior on hardware; **CODE/CI** = source change or passing build, not device verification; **DECISION** = user requirement or agreed direction; **OPEN** = unresolved or unverified. Never mark a feature fixed on compilation alone. Earlier conversation evidence was recovered via targeted historical retrieval, not an exhaustive transcript export. Exact dates/build associations are left unknown when not established. Git dates and quoted timestamps below are UTC unless indicated.

## Product requirements and architecture boundaries

- Android-wide Now Playing presentation/overlay, not an ATOTO-specific app or replacement music library. Phones, Android head units, external displays, portrait and landscape. S23+ is modern-device test target; ATOTO A5L is weak-hardware stress case, not quality target. Wired DeX 1600×900 is another environment.
- Existing Android MediaSession integration: YouTube Music, Musicolet, Samsung Music, BlackPlayer, Spotify and other compatible players. Preserve verified player-provided artwork, never substitute mismatched releases.
- Auto-launch on intentional music playback/skip according to settings, not natural track progression while texting/emailing; navigation audio must not trigger launch. Spoken directions should not remove visible VYBE. Respect navigation-aware suppression.
- Independent theme customization and per-orientation settings where applicable; clearlogos default on, artist text fallback. Artist largest, song next, album smallest; long titles scroll with edge fades. Preserve approved layouts and source-app tap behavior.
- GPU effects should match their names (vortex, light trails, photographic bokeh etc.) and originate from correct artwork geometry. Do not lower selected quality to accommodate A5L or change unrelated approved design. Animated-background speed and artwork motion independently adjustable.
- Artwork: local art takes priority when available; local fanart unlimited, online gallery cap 10; default slideshow 10 seconds and no immediate repeats. Local names: artistnamefanart.jpg, artistnamefanart2.jpg, artistnameclearlogo.png, normalization for punctuation/accents. Source cover first, then cache/exact fallback. MusicBrainz, Cover Art Archive, Fanart.tv; Apple lookup removed. No wrong art to fill a slot.
- Connect transports song info, album artwork, artist backgrounds/logos and synchronized lyrics over local network. Android Bluetooth audio remains separate. No screen-sharing/MediaProjection permissions for routine Connect.
- Pricing direction (not verified release status): initial one-time Pro $9.99, limited free themes, 14-day beta, free Pro for testers. VYBE Setter accepted as integrated Pro scanner/pre-download feature rather than a separate app/license (Nov 17); implementation/release not established.

## Timeline

| Date | Milestone and evidence |
|---|---|
| Oct 5 | **CODE:** Repository created; earliest reachable commit Oct 5. Actual inception may predate repository. |
| Oct 7–12 | **DECISION:** Neon/cinematic responsive Now Playing themes, lyrics, automatic launch, night mode, burn-in protection and navigation. FX direction: reuse audio pipeline and album backdrop; modular effects and device tests. |
| Oct 8–10 | **DECISION/USER TEST:** Navigation audio must not trigger VYBE. Bluetooth Music launched VYBE with metadata but no album art; internet-related tests pending. |
| Oct 19 | **USER TEST:** Some Spotify/YT Music covers missing despite source-app art; Depeche Mode and Tears for Fears fanart missing. Artwork matching expanded; device verification not established. |
| Oct 21–24 | **CODE:** Cinematic/Editorial registration, typography, waveform, fanart-first backgrounds, theme layouts and onboarding revised. |
| Oct 25–26 | **USER TEST:** Wireless Connect metadata and fanart working; Nothing Playing loop resolved, per-theme customization persisted. S23+ handled demanding effects. Natural track progression while texting/emailing did not launch VYBE; selecting/skipping did. [Foreground lifecycle change](https://github.com/azarel444/VYBE/commit/10add98a1d3a3a132e91e3096539f5b7b43080e1). |
| Oct 31 | **USER TEST:** Music-folder onboarding and scanner progress worked on both devices. Wi-Fi off still showed Connected until manual reconnect/refresh; auto-reconnect not verified. **DECISION:** Receiver's local artwork must outrank transferred/online images; local gallery cycles. HTTP fanart errors previously required skip away/back. |
| Nov 1–4 | **CODE/USER TEST:** Drive Maps PiP regression on returning to VYBE (not entering Maps); builds 454–457 attempted recovery. Nov 4 user disabled Maps PiP via settings shortcut and Drive worked; shortcut easy to miss. Lyrics restricted to Typo; Musicolet test lacked lyrics while YT Music supplied them. LRCLIB retries/validation added, not proof of successful local-player lookup. |
| Nov 6–8 | **CODE/DECISION:** Riot typography, theme gallery, phone/head-unit onboarding roles; normal setup must discover/pair/reconnect without IP entry. Original Wi-Fi Direct group head-unit-owned, phone initiates TCP. |
| Nov 9 | **USER TEST:** Disturbed after reinstall/reselect folder still had 8–9s fanart/logo delay and background flash. Cache-first changes not proven. [Signed FNV filename bug fix](https://github.com/azarel444/VYBE/commit/8ea33f502). |
| Nov 10–11 | **USER TEST:** #640 improved blurred album backdrop and Tommy Trash fanart/logo found; missing remix cover tolerated. **CODE:** Separate cache chooser, source cover priority, artist matching, Drive Connect artwork sharing, native-resolution fanart. |
| Nov 12–16 | **USER TEST:** Experimental Wi-Fi audio PCM/AAC, later UDP/RTP briefly played but stuttered/buffered/stopped. #670 unusable; #671/672 attempts not stable. Pairing/reconnect cycles. USB tethering unsuccessful on user's devices. **DECISION:** Remove audio capture/streaming and projection prompts, retain metadata/artwork and Bluetooth. [Removal](https://github.com/azarel444/VYBE/commit/d9e7513995aacd2773135d768c0043f4dfd63799). |
| Nov 16–18 | **CODE:** Synced lyrics through Connect, Typo, Coverflow actual queue/history, high-resolution queue art, prefetch, floor perspective/FX depth. No invented future tracks. Setter direction accepted Nov 17, not established as released. |
| Nov 19–22 | **CODE/USER TEST:** Music Video added, official local YouTube embed and source handoff; repeated transition fixes, original song cover pairing, approved fades/portrait and landscape design, startup poster suppression. See dedicated record below. |
| Nov 20 | **CODE:** Full #851 source lineage verification restored; permanent release signing and certificate verification before artifact. [Signing commit](https://github.com/azarel444/VYBE/commit/6c4c13d55d512b5dde670b12c479ad3786c3b9aa). Preserve signing key; never log credentials. |
| Nov 22–24 | **CODE/DECISION:** GPU FX rewritten with artwork origin, vortex, trails, bokeh, rays, beat sync; Riot-only typography/spacing editor, approved optical corrections and material variations. Coverflow FX between center and side artwork. |
| Nov 26–27 | **USER TEST:** Failed/disconnected pairing became unrecoverable without reinstalling both apps. **CODE:** Reset/Forget/recovery then reversed Wi-Fi Direct ownership. #931 before switch, #932 after. User reported easier pairing after reversal; no recovered confirmation of simultaneous video-over-Connect. |
| Nov 29–30 | **CODE/USER TEST:** #937 BigFan alignment; #938 upcoming-art transfer; #939 FX rendering changes; phone freezing reported. #940 serialized prefetch and coalesced retries, off-isolate encoding and route changes. #941 cache write/restore and queue listener. Actual freeze/cache/prefetch resolution not established. |
| Dec 1 | **USER TEST:** Head-unit fanart rotation irregular (10s to ~1 min), phone correct. #942 receiver-local slideshow/cache. User reports Music Video displays only art on head unit while phone plays video. #943 attempted video-ID/state/receiver embed; explicitly failed user test. #944 adds diagnostics and bounded startup recovery, CI success only. Video problem remains open. |

## Connect: exact architecture switch

Original through #931: head unit owns Wi-Fi Direct group and accepts TCP connection from phone. New #932 onward: phone owns group and TCP listener; head unit dials, verifies phone_hello, replies with receiver hello. Phone remains metadata/art sender; head unit receiver. Connection establishment and identity handling changed, not proof of shared internet.

[Pre-switch #931](https://github.com/azarel444/VYBE/actions/runs/46046745830) · [Post-switch #932](https://github.com/azarel444/VYBE/actions/runs/46052795465) · [Exact switch commit](https://github.com/azarel444/VYBE/commit/e145d6ec44a8fbd285b06a0963198017becc39f7).

Music Video renderer, Now Playing model, screen and MainActivity source blobs identical across switch; vybe_link.dart changed 849 lines. Both versions' metadata packets carried title/artist/album, playing/active, duration/position; neither had video-ID or actual video stream packet. Wi-Fi Direct establishes peer network, not automatically an internet route. Hotspot/LAN may permit both internet and Connect if supported; on user's A5L hotspot and Wi-Fi Direct cannot coexist with Bluetooth in tested configuration. Do not infer internet from connected TCP.

Preserve identity verification, saved pairing, reset/forget, no stale retry loops, normal no-IP setup. Test fresh pair, reconnection, background/foreground, network loss and failure recovery without reinstall.

## Music Video: confirmed history versus current issue

Original source implementation: official YouTube iframe/WebView on displaying device, verified current YouTube Music MediaSession ID, pause local source for video audio handoff, recover audio on fallback, next/previous handling, preserve original album art distinct from video thumbnail. No raw video saved or sent through Connect in original code. [Initial renderer](https://github.com/azarel444/VYBE/commit/ef4af8252) · [Native handoff](https://github.com/azarel444/VYBE/commit/0e2867973) · [Startup poster suppression](https://github.com/azarel444/VYBE/commit/b7cc3c36afe8ff0fe407421662c90ddf3a3c1f59).

Recovered direct user statements:
- Nov 20, 19:45 UTC: “the atoto cant load anything from internet if its connected to wifi direct and buetooth. It would have to connect to hotspot from the phone and it cant do both”
- Nov 20, 19:56 UTC: “You couldnt get anything to send over wifi direct without all those redicilous screen sharing steps so if that shit would be needed its a waste of time”
- Nov 21, 18:07 UTC: “This one started with that black and white placeholder and then loaded thr video it was unstable for about 10 seconds the played stable”
- Nov 21, 21:12 UTC: “It only struggles when its doing it through s network.”
- Recovered Nov 21 test context identifies hotspot for successful head-unit video. Simultaneous Connect status was not established. Earlier discussions contemplated device-only video, since user rejected projection workflow and did not want hotspot dependence due to plan limits.
- Dec 1: user says phone video plays but head unit never even attempts to load it, only album art. #943 did not fix. User recalls it previously worked through Connect; available history does not establish a successful raw stream or simultaneous Wi-Fi Direct video test.

**OPEN:** #943 added video-ID/state/position transfer and muted receiver-local YouTube embed, NOT video transport. #944 exposes video-ID, receiver status and YouTube connectivity diagnostics. These are new attempts, not a proven restoration of old streaming. Verify exact network mode, phone ID/state, received ID, playback trigger and head-unit internet separately before changing architecture again. Do not claim prior stream success or present internet requirement as new user approval. No screen sharing.

## Cache and prefetch contract

Independent persistent cache location (not tied to removable music drive). Cache-first current artwork, preserve valid player cover, local/exact online fallback. Avoid repeated downloads; local artwork on receiver wins. Canonical portable cache uses hashed .bin filenames; scanner counts jpg/jpeg/png/webp, so zero scanned images does not prove zero cache files. Verify actual writes/readback and folder access, not just code. User repeatedly reported slow loads and empty cache folder.

Prefetch real positive upcoming queue slots only; shuffle prediction depends on what player exposes. Prepare future album cover, fanart and logo on phone, send before transition, receiver saves/restores promptly. Current artwork stays responsive; bound and serialize work, do not starve video/UI. #941 implements persistence and queue updates, #942 prepares up to ten transferred gallery images and receiver timer; manually installed galleries unlimited. Both require device validation. Receiver should rotate every configured 10 seconds once multiple slides available, without relying on new packet per slide.

## Theme/design register

These are requested behaviors, not verified completion claims.

| Area | Preserve or verify |
|---|---|
| Muzine | Artist/logo above song/album; center side group, portrait credits above artwork; align album/record top and progress; cover tap opens source. |
| Focused | Artist prominent, eliminate side gap, correct portrait scale; retain waveform/visualizer. |
| Side-by-Side / Edge-to-Edge | Center information, no unwanted right gap, true edge-to-edge without grey margins. |
| Orbit | Correct preview mapping; portrait bottom fade. |
| Typo | Lyrics only in lyric themes; lyric tap opens source; FX origin matches actual background. |
| Drive | Info below navigation, dynamic colors, square cover, Connect artwork, Maps return behavior. |
| BigFan / Fan | Center credits, wider faded text, aligned cover/title. |
| Editorial / Cinematic | Dark monochrome backing, colored divider, waveform from divider. |
| Diagonal | Dark monochrome panel; portrait centered wide metadata, logo above album, fade over art/background. |
| Coverflow | Actual queue/history, angled side art slides under center, deep shadows, darker smaller sides, floor/horizon, center stroke/glow, high-res side covers, no duplicate previous sleeve, FX between depth planes, no progress bar. |
| Record Cut | Darker inner circle, no vertical seam. |
| Music Video | Approved fades, portrait sleeve without record, landscape sleeve/record, actual song cover not video thumbnail; fanart fallback uses shared artwork settings. |
| Riot / FX | Riot-only spacing editor across glyphs, preserve approved kerning/licensing choice; distinct GPU materials, artwork-derived colors, adjustable motion and light rays; smooth FX library navigation. |

## Current build matrix

| Build | CI | Device evidence |
|---|---|---|
| [#937](https://github.com/azarel444/VYBE/actions/runs/46311128240) | Success | Candidate comparison baseline before recent prefetch/FX changes, not proven full baseline. |
| [#938](https://github.com/azarel444/VYBE/actions/runs/46461966212) | Success | Upcoming artwork transfer/priority changes; not proven ahead-of-track delivery. |
| [#939](https://github.com/azarel444/VYBE/actions/runs/46474124168) | Success | Freezing reported in this development period. |
| [#940](https://github.com/azarel444/VYBE/actions/runs/46488265076) | Success | Stability patch; validation incomplete. |
| [#941](https://github.com/azarel444/VYBE/actions/runs/46498684719) | Success | Cache/queue patch; no confirmed device pass. |
| [#942](https://github.com/azarel444/VYBE/actions/runs/46672154653) | Success | Gallery/timer change; consistency unverified. Video failure subsequently reported. |
| [#943](https://github.com/azarel444/VYBE/actions/runs/46694147827) | Success | User says video still absent. |
| [#944](https://github.com/azarel444/VYBE/actions/runs/46697545784) | Success | Video diagnostics; latest device outcome unresolved. |

## Regression gates

For each test record build/SHA, device, player, network mode, settings, steps and actual outcome. Do not replace older proven behavior without comparing exact source and test evidence.

- Connect: first pair, auto/manual reconnect, failure recovery, background/foreground, local artwork precedence; metadata/art/lyrics changes, no reinstall.
- Music Video: standalone phone, standalone head unit with internet, Connect separately by transport; verified embeddable video, next/previous, fallback, song cover, no duplicate audio; independently check ID, trigger, internet. Do not claim Wi-Fi Direct video stream without a passing test.
- Cache: actual directory/write/readback, repeat after restart/reinstall with permission, load times, local scan vs portable cache distinction. Real queue prefetch on both devices before skip, shuffle when exposed; 10-second local gallery rotation and saved slides.
- Stability: normal playback, multiple FX and FX gallery, theme/orientation/settings routes; no force-close or reduced quality.
- Layout: approved typography, logo and cover fallback, transitions, color and navigation; preserve prior fixes.
- Release: exact active branch, correct APK lineage, permanent signed update installs over previous without reset; device confirmation before marking complete.

## Update template

Append dated entries for substantive changes, and preserve failed attempts.

```
Date / UTC:
Build / run URL / commit / branch:
Requested change:
Previously working behavior and constraints:
Implementation (files, rationale):
CI result:
Device test (device, player, connection mode, steps):
Actual result: PASS / FAIL / PARTIAL / NOT TESTED
Regressions or limitations:
Follow-up / rollback reference:
```

Use this file across future conversations. Keep test-confirmed, code-only, failed, and planned work distinct. Correct unsupported earlier conclusions transparently. A passed build is not a passed device test.

## Coverage

GitHub active-lineage snapshot: 1,209 unique reachable commits from October 5 through December 1. Includes merged history, not disconnected experimental-branch-only commits. Repository-wide workflow index: 953 unique runs (API total 953); success 841, failure 111, cancelled 1. Build numbers not interchangeable with commits or actual installed APKs. Narrative based on recovered historical conversations and GitHub source/history, including present conversation. Complete chat export was not available; more historical user tests can be appended when retrieved. This is a starting baseline, not a claim of exhaustive conversation coverage.

## Dec 2 — recurrent phone freeze / receiver discovery BUSY

**USER TEST:** Phone froze again; head unit reports “Cannot register VYBE discovery request (Android code 2)”, zero available phones. Installed APK number not provided; #944/#945 was prior baseline. Android code 2 is WifiP2pManager.BUSY; screenshot establishes receiver registration failure, not phone freeze cause.

**CODE:** Discovery registration previously failed immediately on BUSY. Added two bounded recovery attempts, stopping discovery and clearing stale service requests before a delayed re-registration, with generation/channel guards and a timeout. No group ownership or pairing redesign. Phone-side code also had immediate repeated failed album transfers and unlimited missing clearlogo ACK retries; added cooldown/bounded attempts and moved current album/fanart/logo base64 JSON encoding to the same background-isolate helper already used for prepared assets. Image resolution and packet formats preserved. These are concrete risk reductions, not proof of ANR root cause.

**TEST:** CI and device tests pending. Validate phone remains responsive during playback/disconnect; head-unit discovery recovers without reinstall; album/fanart/logo transfer and gallery/preload unaffected. If phone freezes again, obtain Android ANR/exit evidence and establish exact playback/connection context before further fixes. Music Video architecture unchanged.

## Dec 2 — saved Wi-Fi Direct auto-reconnect after Wi-Fi cycle

**USER TEST:** After disconnecting VYBE Connect, turning Wi-Fi on and opening both apps with auto-connect enabled, user still has to create Wi-Fi Direct manually on phone and search manually on head unit. Expected automatic phone host and verified saved head-unit join without taps.

**CODE:** Existing recovery required transient _directRequested to stay true; disabling Connect or non-forget reset cleared it. Wi-Fi Direct state-enabled event only updated status. Restore saved Direct request on cold init, resume, re-enable and Wi-Fi disabled-to-enabled transition after short settling delay. Clear stale radio, scan, advertisement and Direct socket state on Wi-Fi off. Auto-resume requires saved verified identity, Connect enabled, auto-connect enabled, Direct preference; Forget/manual mode preserved. No role or network architecture changes. Previous BUSY/encoding patch retained.

**TEST:** Pending build and hardware confirmation. Pair once, enable auto on both, disconnect / Wi-Fi off then on, reopen both apps in either order; expect automatic phone host and saved head-unit join without taps. Also test Connect off/on with saved identity, manual-only, Forget and shared LAN.

## Dec 2 — foreground hang diagnostics

**USER TEST:** Phone opens to VYBE, all animations stop and taps have no effect (also happened inside Settings); force-close necessary. Requested a crash report capable of recording a hang, not only an exception. Exact cause unverified.

**CODE:** Added local foreground watchdog on independent Android worker, 2-second independent main-thread and Flutter UI-isolate heartbeats, startup grace period, one persisted report per detected hang episode with atomic file commit. Captures timing, last screen/theme, connection and artwork workload flags, Android native operation, Java/native heap and selected Java thread stacks. Report available in Settings > General > Stability diagnostics > Crash & freeze report > Copy report after restart; Android 11+ historical process exits and retained ANR trace included. No automatic uploads, no song titles, artist names, IP addresses or credentials in custom breadcrumbs. Android system trace may include its own details. Distinguishes native-main stall from missed Flutter heartbeat; cannot capture live Dart stack from Java. Force-stop after capture preserves report, immediate kill before threshold may not. No playback, rendering, caching or network behavior changed.

**TEST:** CI/device validation pending. Reproduce actual hang, leave app visible for 15–20 seconds if safe before force-close, reopen and copy report. Verify healthy playback/menu/background does not produce false hang reports. Do not declare ANR cause without evidence.


## Dec 4–6 — HAUDIO confirmed performance baseline and regression (recorded Dec 6)

**USER TEST — confirmed performance reference:** Build [#967](https://github.com/azarel444/VYBE/actions/runs/47442460923), commit `da6e850015b16636d7e38b201d5ee675c3786c4e`, CI success. On Dec 4 at 23:22 UTC the user reported “This version is waay faster. Its not really giving me lag now”; performance “waaay better.” Earlier that evening, animated backgrounds with performance settings enabled were reported “100% usable now.” Do not infer that every effect or theme was fixed: Electric Arcs orientation, Cover Glow, Particle Currents and Coverflow still needed work. Exact settings for every test are not established. This is the recovered hardware-confirmed performance reference, not a claim that #967 was the last good APK.

**CODE/CI:** #963 introduced adaptive background render scale 0.38/0.60/1.0, real frame timing governor, cached popup control surfaces and simpler flat motion transforms. #964 reduced shader arithmetic; #965 refined low-tier GPU effects and FX browsing. #967 retained those changes. Later #972 added standby optimizations; #982 retained the selected theme on standby. Subsequent Ambient Sync changes do not authorize altering rendering. #993 and #994 failed CI; their source changes were not released as APKs. #995 forced 1.0 scene render scale in Auto and removed adaptive lightweight motion; user explicitly rejected this. #997 restored the pre-#995 rendering files. #1000 contains Edge-to-Edge contain-fit artwork fix (CI success, device verification pending).

**USER TEST — regression:** Dec 5: MVP video on HAUDIO plays at very low frame rate although video in other apps is smooth; earlier ATOTO buffering was distinct from playback frame rate. Animated backgrounds in Auto then reported choppy and controls less responsive. Dec 6: #995 performance changes rejected; user states adaptive performance was lost. Following rollback, user still reports backgrounds chugging and lagging. Exact installed APK for each intermediate test not established. **OPEN: restoration not confirmed.**

**Source comparison:** #967 versus #1000: fx_adaptive.dart and the scene resolution selector are unchanged; #1000 still passes `_sceneRenderScale` to GoldenHourBackground. GoldenHourBackground differs from #967 only in pause/resume ticker lifecycle, not scale selection or texture production. Other changes include standby, model queue art checks, ambient lighting and FX changes. The source comparison does not identify the actual regression cause. Do not declare fixed or force full resolution, reduce FX quality, cap live frame rate, or change governor thresholds to guess at a solution. Compare runtime scale, actual delivered FPS and workload to #967's known hardware test before changing another rendering component. Preserve newer lighting, artwork, layout and connectivity fixes; no wholesale application rollback without approval.

**DECISION — mandatory regression gate:** Before modifying any established subsystem, read this log, identify the hardware-confirmed build and compare exact source. Preserve unrelated features. Keep user test versus code/CI separate. Append new test outcomes including exact build when available; do not silently replace a confirmed implementation. The current development branch is `vybe/genre-fanart-signed-20261203`. This entry is a documentation-only correction; no runtime code changed.


## Dec 14 — AmbiSync post-release beta

**DECISION (user):** AmbiSync remains explicitly labeled Beta after VYBE's general release while controller compatibility and reliability mature. Incomplete lighting support is not a release blocker for the core app. The goal is broad Bluetooth lighting compatibility, not USB lighting and not Zengge exclusivity. Do not promise universal support: Bluetooth discovery is standardized, but light-control protocols and hardware capabilities vary.

- Preserve the physically tested Zengge/IOTBT connection and solid-color/chase behavior; unresolved gradient and per-output mapping remain open.
- Expand with independent protocol adapters, identification from advertised data and discovered GATT services/characteristics, capability-based controls, and a guided RGB verification test. Respect upstream code licenses; verify packet formats with software tests. Never send arbitrary commands to unidentified devices.
- Distinguish hardware-verified, experimental, and unsupported controllers. Recruit beta users with other Bluetooth lighting hardware for optional diagnostic exports and physical verification; the owner need not buy every controller.
- Present a clear Beta label and compatibility notice before setup: some controllers may not connect, render colors accurately, or support all effects. Make AmbiSync optional; failure must not affect core VYBE playback or Connect. Welcome compatibility reports without promising immediate fixes. Beta labeling does not remove consumer rights or excuse misleading claims.
- Remove the Beta designation only after sufficient hardware testing, reliable reconnection and color delivery, and stable compatibility across supported controller families. No fixed completion date or universal guarantee.

**STATUS:** Product/release decision only. No runtime implementation or APK build requested by this entry.


## Dec 14 — Onboarding refresh and optional guided tour

**APPROVED PLAN (user):** Refresh the outdated onboarding instructions and add an optional full interactive app walkthrough before public beta. The app has grown substantially since the original onboarding was designed.

- Audit existing onboarding, actual buttons, gestures, settings, feature availability, and both screen orientations before implementation; keep illustrations and explanations aligned with current UI.
- Keep essential first-run setup short: device configuration, necessary permissions, local music/artwork folder access, auto-launch/navigation preferences, performance defaults, and optional Connect setup. Preserve working permission flows; distinguish required and optional permissions.
- After essential setup, offer **Take the guided tour** or **Skip and start listening**. Tour is entirely optional, can be exited at any step, and does not gate normal playback. Use highlighted actual controls and concise explanations where practical; no destructive actions or involuntary changes to saved customization. Provide a usable demonstration when no track is playing.
- Modular tour chapters: main screen/buttons/gestures/transport; theme selection and per-theme/orientation settings; Quick Customize/floating controls; artwork, animated backgrounds and fallback order; genre lookup and manual selection; typography/clearlogos; visualizers; visual FX; MVP music video and fallback; VYBE Connect; AmbiSync (explicit Beta/compatibility notice); advanced settings/performance/cache/auto-launch/diagnostics. Verify actual available features and access restrictions in the audit rather than assuming all controls exist.
- Add Settings > Help & Tutorials with restartable full tour and individually accessible chapters. Contextual first-use tips are dismissible, nonintrusive and not repeatedly shown after dismissal. Existing users can access the new tour without repeating permissions or resetting onboarding.
- Adapt to portrait/landscape, phone/head-unit layouts, available capabilities and Free/Pro access. Offline instruction content; avoid audio interruptions and unnecessary performance overhead. Make future chapters easy to add as features evolve.
- Acceptance tests: complete/skip/exit/restart; individual chapters; existing-user migration; no active track; both orientations and device classes; restricted or unavailable features; no playback or settings regressions.

**STATUS:** Approved pre-beta requirement, implementation pending. Documentation only; no runtime changes or APK build.


## Dec 14 — Pre-beta refinement and auto-launch test status

**USER TEST UPDATE:** Most functionality appears to be working as intended. Auto-launch works; user plans additional head-unit tests to compare launch triggers with phone behavior. User reports strong phone behavior and considers head-unit-specific restrictions a likely source of intermittent launch issues. This is a user test observation and hypothesis, not a verified root cause for every launch failure.

**RELEASE DIRECTION:** Prioritize visual refinement, remaining artwork, updated onboarding and optional guided tour, and focused regression testing rather than broad architectural changes. Preserve functioning auto-launch behavior. Investigate reproducible app-side regressions; document manufacturer/OS restrictions and practical setup guidance where applicable. Do not make universal head-unit compatibility a release gate, or promise that VYBE can bypass OS restrictions. AmbiSync remains optional Beta after release as previously agreed.

**STATUS:** Documentation only. No runtime changes or APK build.


## Dec 14 — Pro artwork entitlement

**USER DECISION:** Artist fanart and genre artwork are VYBE Pro features. Include local and online artist fanart, genre artwork selection, automatic genre artwork lookup and genre-art fallback in the Pro artwork entitlement. Preserve standard album artwork for Free users. Do not unnecessarily disable unrelated metadata or features solely because artwork is gated. Finalize entitlement enforcement across settings, Quick Customize, background selection, automatic fallback and VYBE Connect consistently before release. Preserve saved Pro preferences across entitlement changes. Remaining Free/Pro allocations are not decided by this entry.

**STATUS:** Product decision recorded; no runtime changes or APK build.


## Dec 14 — Expanded Pro visual entitlement

**USER DECISION:** All extra artwork collections and animated backgrounds are Pro features, in addition to the previously confirmed local/online artist fanart and genre artwork. The original album-art-based experience remains the Free baseline. Premium animated scenes must be gated consistently whether using the live shader or equivalent local video fallback; hardware performance must not change entitlement. Future extra artwork collections are Pro by default. The purpose is a meaningful upgrade incentive rather than deliberately degrading the Free experience.

Before release, audit all selection surfaces, saved preferences, automatic fallback paths, caches, and VYBE Connect to enforce the same entitlement without resetting preferences or affecting standard album artwork. Update onboarding and the Pro feature description accordingly. Exact allocation of other features (themes, visualizers, effects, etc.) remains a separate decision. Planned one-time Pro price remains $9.99 unless changed by the user.

**STATUS:** Product decision only; no runtime changes or APK build.


## Dec 14 — VYBE Setter post-release roadmap

**RELEASE DIRECTION:** User proposes deferring VYBE Setter (integrated local library scanner and bulk fanart/clearlogo acquisition) until after initial VYBE release, alongside the earlier proposal to defer AmbiSync. Treat these as post-launch feature updates rather than initial-release blockers. Preserve existing work; do not delete working code or interfere with the standard artwork pipeline. If deferred features are present in initial-release builds, gate their public entry points and omit them from initial-release onboarding and advertised available features. Recommended: include both in existing Pro entitlement when released; update order and timing not finalized. AmbiSync remains Beta when introduced. Focus initial-release work on visual polish, remaining artwork, onboarding, regression tests, entitlement and distribution. Pro pricing is under reconsideration; do not treat original $9.99 as finalized.

**STATUS:** Roadmap documentation only; no runtime changes or APK build.


## Dec 15 — MVP fallback FX restoration

**USER REPORT:** FX do not render in MVP with album, fanart, genre art or animated fallback backgrounds; artwork-centered emitters must originate from album art.

**SOURCE FINDING / CHANGE:** Root shared FX deliberately excluded MVP, and MVP owns a separate backdrop stack above the root. Reuse the shared shader, Canvas and particle FX within MVP's actual fallback stack only (including startup artwork), retain its independent VHS overlay and existing video playback/fades/transport, and add a visible-sleeve rectangle anchor for GPU and Canvas emitters in both orientations. Reuse localized Cover Bloom behind the sleeve, separate from MVP's existing halo. A verified video, even paused, retains the existing no-background-FX behavior. Preserve existing adaptive quality and standby rules. No unrelated feature changes. CI and physical verification pending.


## Dec 15 — Ten new animated backgrounds, live approval only

**USER DIRECTION:** Implement all ten planned scenes before expanding genre artwork; user wants to see them running in VYBE. Do not render any new fallback videos until all ten have been approved.

**IMPLEMENTATION:** Add Liquid Chrome, Aurora, Deep Space, Electric Storm, Prism, Ember, Hyperspace, Bioluminescence, Ocean Abyss and Digital Rain as original procedural shaders (stable IDs 20–29), registered in the existing animated scene picker, profile settings and shared renderer. Preserve the five existing shader/video scenes, their IDs, signing and decoder. New scenes are live only, with existing adaptive resolution, motion and palette controls; no new video files or changes to the existing CI render matrix. Initial visual design and runtime performance remain subject to user approval and device tests. Build includes the previous MVP FX correction.


## Dec 16 — New scene movement refinement

**USER TEST (#1049):** Most of the ten new backgrounds appear almost static. Visual approval not granted; no new video fallbacks may be generated.

**SOURCE FINDING / CHANGE:** All ten shaders consume the existing live scene clock, but several initial spatial motion rates are extremely slow at the default 65% speed. Increase and differentiate motion inside the ten new shaders: advect chrome folds, sweep and deform aurora curtains, transport nebula clouds with star parallax, move storm clouds and deform lightning branches with restrained illumination, continuously rotate and translate prism facets, lift smoke and sparks, accelerate hyperspace travel, transport luminous currents and particles, sway underwater rays and caustics, and strengthen downward rain travel. Keep existing shader clock, speed slider, palettes, quality governor, five approved backgrounds and their video fallbacks unchanged. Do not render new videos. Build/visual validation pending; exact on-device cause of the near-static appearance has not been verified.


## Dec 16 — Connect resume and Prism visual refinement

**USER REPORT:** Head unit in Connect mode can pause and change tracks but cannot resume from Play; phone Play works. Prism looks like a repeating diagonal grid rather than the approved optical-refraction concept.

**CHANGE:** Receiver sends explicit play/pause rather than an ambiguous toggle, with legacy toggle reception retained. Sender targets its original source-package media session, preferring matching raw track metadata, and issues explicit transport control or a targeted media key when the action is not advertised. Remote commands no longer fall through to the receiver's local session. Leave next/previous/seek, video, and connection discovery paths unchanged. This addresses plausible stale-state/session-selection problems; actual player behavior requires testing, and a successful method dispatch does not guarantee playback resumed. Replace Prism's repeating tessellation with independently moving, finite glass facets, spectral dispersion and moving refracted light beams. No new videos until approval. CI and device verification pending.


## Dec 16 — Prism optical redesign after #1051 rejection

**USER TEST:** #1051 Prism still looks like colored triangle outlines, not the original reference with asymmetric bright optical intersections, transparent faces and directional spectral dispersion. No visual approval.

**CHANGE:** Replace the entire triangle-edge renderer with three moving optical focal points, broad filled translucent light fans, wavelength-separated beams originating at each focus, white-hot diffraction stars, and a dimmer secondary light. No repeating or closed outline geometry. Existing uniform layout, animation speed/palette controls, all other shaders, transport and video-fallback policy unchanged. Compiled and rendered three 960x540 still frames at times 0, 1.3 and 2.6 seconds using local Mesa OpenGL/EGL with FlutterFragCoord mapped to gl_FragCoord. Inspected first frame; actual Android rendering and visual approval pending. No new fallback videos rendered.
