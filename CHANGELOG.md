# Changelog

Notable changes to this mod, newest first. Versions follow [Semantic Versioning](https://semver.org/) and are tagged in Git as `vX.Y.Z`.

## 1.0.0 – 2026-12-27

First release.

- Climbing onto ledges that are too high for a normal jump: up to two and a half blocks high, with a climbing animation that other players see too.
- Catching a ledge in the air, e.g. after a running jump over a gap or a jump that falls short, also while still a little away from the wall.
- Climbing out of still water when swimming at the surface.
- Setting `ledge_climb_hold_jump`: forward and jump must be held until the player is up (default), or a short press on jump is enough. Walking backwards cancels the climb.
- In multiplayer, the mod accounts for the connection delay, so that climbs start where the player really is.
- Players whose client hung during a climb are put onto the ledge.
- Setting `ledge_climb_trace` for debugging (shown only with "Show advanced settings").
- Description translated into Chinese (simplified and traditional), Dutch, French, German, Italian, Japanese, Polish, Portuguese (Brazil), Russian, Spanish and Ukrainian.
- API for other mods: `ledge_climb.find_ledge` and `ledge_climb.try_climb`.
