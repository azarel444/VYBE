# VYBE — Future Animated Background Concepts

Concept backlog saved December 9, 2026. All ten now have initial live shader implementations for visual approval; no new video loops are authorized yet. The order below preserves the original concept list; implementation order has not been decided.

| Background concept | Visual appearance |
| --- | --- |
| Liquid Chrome | Flowing reflective metallic surfaces |
| Aurora | Layered atmospheric ribbons of northern lights |
| Deep Space | Nebula clouds, drifting stars and cosmic dust |
| Electric Storm | Volumetric clouds with branching electrical energy |
| Prism | Moving crystalline structures with refracted light |
| Ember | Rising embers, rolling smoke and glowing heat distortion |
| Hyperspace | Cinematic high-speed light tunnels |
| Bioluminescence | Organic glowing currents and floating particles |
| Ocean Abyss | Underwater light shafts and atmospheric currents |
| Digital Rain | Futuristic streams of illuminated digital particles |

## Development standard

- Develop the high-quality original real-time GPU shader first; do not constrain its design to the weakest hardware.
- Generate seamless matching video loops directly from that shader, with dedicated landscape and portrait compositions (1280×720 and 720×1280, 30 FPS, local H.264).
- Reuse the existing automatic renderer selection and decoder. Capable devices render live; devices unable to maintain smooth rendering use video fallback without user intervention.
- Preserve the existing animation speed, darkness and album-color controls. Aim for visually indistinguishable rendering paths; video color matching and music reactivity may require further work.
- Keep assets available offline and cache generated loops across builds.
- Preserve the five existing backgrounds and the working playback engine. Validate new scenes in both orientations and test on phone and head unit.
- Bundle meaningful implementation changes rather than trigger separate APK builds for each small step.

## Current baseline

Golden Hour, Neon Ribbons, Club Stage, Lightstorm and Neon Club already have video fallback loops. All five were reported to play smoothly on the head unit. These ten concepts are additions, not replacements.

## Dec 15 — Approval build

User explicitly requests testing all ten animations in the actual app before generating their video fallbacks. Add stable IDs 20–29, preserve existing IDs and five existing video clips, register new shader assets and use existing live renderer, speed, palette and adaptive quality. New scenes are deliberately live-only until the user approves all ten; CI continues to render/restore only the original five. Do not expand the video-rendering matrix or create new MP4s before approval. The initial shaders target the approved contact-sheet concepts; exact visual fidelity and device performance require testing.
