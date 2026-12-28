/// Native video is a compatibility path, not the default phone renderer.
/// FX performance mode reduces live render scale on phones; global frame
/// timings are not evidence that their GPU cannot run a specific shader.
bool preferBackgroundVideo({
  required bool available,
  required bool headUnit,
  required int qualityMode,
  required bool shaderFailed,
}) {
  if (!available) return false;
  if (shaderFailed) return true;
  return headUnit && qualityMode != 2;
}
