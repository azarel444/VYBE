# VYBE genre fanart

All 15 WebP assets for the 12 supported genres are included in this directory. `manifest.json` lists the paths; `lib/genre_fanart.dart` uses the same stable identifiers and variant counts.

Test checklist:
- In Bigfan or Muzine, choose Genre artwork > Prefer genre, then manually select each of the 12 genres.
- Switch to Automatic and test a player that publishes genre metadata, plus an online catalog match and an unknown genre.
- In Fallback mode, verify existing artist artwork wins when available.
- Check Indie, Hip Hop and Electronic rotation, including portrait cropping.
- Test VYBE Connect with matching genre settings and the same APK on both devices.
- Verify existing album art, clearlogos and explicit background overrides are unchanged.
