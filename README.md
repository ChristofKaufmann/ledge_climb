# Ledge Climb

[![ContentDB](https://content.luanti.org/packages/ChristofKaufmann/ledge_climb/shields/title/)](https://content.luanti.org/packages/ChristofKaufmann/ledge_climb/) [![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) [![Luanti 5.9+](https://img.shields.io/badge/Luanti-5.9%2B-informational)](https://www.luanti.org/) [![Games: any](https://img.shields.io/badge/games-any-green)](https://content.luanti.org/packages/?type=game)

A Luanti mod that lets players pull themselves up onto ledges that are too high for a normal jump, up to two and a half blocks.

Walk up to a wall that is two blocks high and keep walking towards it while you jump: the player reaches up, pulls themself up and steps onto the ledge in under a second. This works from a running jump over a gap too, and a jump that falls short can still catch the ledge.

![Climbing sequence in Minetest Game](screenshots/climb-sequence.webp)

## Overview

- Walk towards a ledge, look at it and jump. Jumping in place, sideways or backwards is a normal jump.
- Ledges up to two and a half blocks high can be climbed, e.g. a slab on top of a wall two blocks high. A wall three blocks high is too high.
- A ledge can also be caught in the air, during a jump or a fall, unless the player falls fast.
- Swimming at the surface of still water, the player can climb out onto a ledge up to two blocks above the water. Shallow water works like land.
- By default, hold forward and jump until you are up (a bit less than half a second). Releasing one of them or walking backwards cancels the climb.
- There must be room on top of the ledge and above the head. Thin nodes such as fence posts and glass panes, ladders and nodes higher than a block are not ledges. Slabs work: a bottom slab on a block is a ledge of 1.5 blocks.
- No climbing while flying, on a ladder, attached to something (e.g. a boat) or with the head under water.

## Settings

In the main menu under *Settings → Content: Mods → Ledge Climb*:

- **Hold jump to climb** (default: on): forward and jump must be held until the player is up; releasing them earlier cancels the climb. Turned off, a short press on jump is enough.

## Compatibility

Works with Minetest Game, Mineclonia, VoxeLibre and other games whose player model has the usual arm, leg and body bones. Needs Luanti 5.9 or newer. Tested on Luanti 5.18.

## Installation

In the main menu of Luanti, open *Content → Browse online content*, search for "Ledge Climb" and install it. Then enable the mod for your world.

Alternatively, copy or clone this folder into the `mods` folder of your Luanti user directory.

## More

- [CHANGELOG.md](CHANGELOG.md): changes between versions.
- [CONTRIBUTING.md](CONTRIBUTING.md): the exact rules, the API for other mods, debugging and tests.

## License

MIT, see [LICENSE](LICENSE).
