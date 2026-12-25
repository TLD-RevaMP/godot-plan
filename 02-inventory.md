# 2. What we have, and what the switch does to it

This lists everything TLD RevaMP and our mods are made of, and sorts it by how tied it is to Unity, BepInEx and
Harmony. The numbers come from the public `dev` branch of
[TLD-RevaMP](https://github.com/TLD-RevaMP/TLD-RevaMP) and the `main` branch of
[TLD-Mods](https://github.com/TLD-RevaMP/TLD-Mods) on 2026-12-13. The features were brought up to RevaMP 0.70.5
(protocol 67, mod API 11) on 2026-12-25; the file counts are still those of 12-13.

## The short version

- **Almost no code runs as it is.** RevaMP is a BepInEx plugin that patches the Unity game's own C# classes with
  Harmony. The Godot game will have different classes, different code and a different engine. None of those
  patches apply.
- **The designs, the rules and the server logic carry over.** We know how to sync a world where players are
  hundreds of kilometres apart, how ownership of a car or an item moves between players, how a join loads, how
  to budget bandwidth, how mods must match, how a catalog installs mods. That knowledge is the valuable part.
- **About a quarter of the networking files have no engine code in them** (48 of 203). They are rules, codecs and
  bookkeeping. They are the first candidates to move into an engine-free library.
- **Our tests and tools mostly drive the Unity game.** The test bench's machine-side parts (admission, launch
  guard, privacy scan) carry over. The game-driving scripts do not.

## How tied each piece is

"Carries over" means usable with little change. "Rewrite" means the idea stays but the code is written again for
the new game.

### Multiplayer core and wire protocol

| What | Size | Tied to | Carries over | Rewrite |
| --- | --- | --- | --- | --- |
| Session, players, join, host and server (`src/TLDRevamp/Net`) | 203 files, about 41,000 lines | Unity objects and physics, the game's classes through Harmony | Client-server design, interest tiers by distance, ownership and leases, join loading, edit chains, bandwidth rules, send outbox, build check | Every hook into the game: what a car, item, part, tank, door or animal is, and where the game changes them |
| Engine-free networking files | 48 of the 203 (for example `NetBuffer`, `SendOutbox`, `BandwidthRules`, `InterestRules`, `ClockMath`, `CompactPoseCodec`, `ModCatalog`, `ModInstall`) | Plain C# | Most of the code, if the new mod is C# | Nothing, if C#; a port, if GDScript or C++ |
| Wire protocol (`docs/PROTOCOL.md`, version 64) | 64 versions of history | The Unity game's objects | The framing, the quantised positions (whole centimetres, global double-precision coordinates), reliable and unreliable channels, version and build checks | Every game-specific message. A Godot session can't talk to a Unity session; that is a clean break, version 1 again |
| Transport (`SteamTransport`, `SteamCompat`) | Steam Networking Sockets through the game's own Steamworks.NET 20.2 | What the game ships | The design: Steam relay, no port forwarding, Steam identity | The binding: it depends on whether and how the Godot game ships Steam |
| World sync (`Fixes/SameWorld`, terrain mode sync) | 10 files | The Unity game's seeded world generation | The principle: send the seed, not the world, and prove both sides build the same world | All of it. We don't know yet whether the new world generation is deterministic |
| Dedicated server (`Net/DedicatedServer.cs`) | Not launched today | Unity headless mode | Server logic | The launch, unless Godot's headless mode works for the game |

### Mod API (MpApi)

| What | Tied to | Carries over | Rewrite |
| --- | --- | --- | --- |
| `TLDRevamp.Multiplayer.dll` (API 11 in 0.70.5; about 940 lines at API 8) | Unity types (`GameObject`, `Vector3`, `Color`) in its signatures | The shape: register a mod and its object types, records, edits asked of the owner, ownership hooks, events, a shared clock, session-wide settings, replay channels. The limits (8 KB records, 1 KB edits, 60 messages a second) | The types (Godot's `Node3D`, `Vector3`, `Color`) and, if the game is GDScript, the language |
| Mods-must-match at join, missing-mod list | Engine-free rules | Most of it | The screen |
| TLD Loader mod converter and scanner (`docs/MODDING-MULTIPLAYER.md` section 7) | The Unity TLD Loader | Nothing useful | Not needed: Unity loader mods won't run on Godot |

### Mod browser and catalog

| What | Tied to | Carries over | Rewrite |
| --- | --- | --- | --- |
| Catalog (`packaging/mods.json`), GitHub release downloads, download counts, icons | Nothing engine-specific | The format, the release flow, the review rules for adding a mod | A new field for which game (Unity or Godot) a mod is for |
| Install, update, versions, keep, disable, remove (`ModInstall`, `ModFiles`, `ModActivation`) | BepInEx folder layout | The logic | The folders and the load step for the new game |
| Mods screen and settings card | Drawn with the Unity game's own menu pieces; settings read from BepInEx config | The behaviour as written in the docs | The drawing, and a new settings source |

### Game fixes

| What | Size | Carries over | Rewrite |
| --- | --- | --- | --- |
| Game bug fixes (`Fixes/GameBugs`) | 38 files | A checklist of bug kinds to look for in the new game: items falling through the ground at load, frozen trailers at load, odometer not saved, blank plates and so on | The fixes. The new game will have its own bugs, and may have fixed these |
| Performance (`Fixes/Performance`) | 42 files | The measuring method (profile per part first) and the bench numbers to compare with | The fixes. They target the Unity game's hot loops |
| Features (`Fixes/Features`): terrain distance, driving assists, render options, starting fuel, trailer brakes | 14 files | The ideas, and the settings players liked | All of it |
| FSR 3 (`Fsr3Unity`), Unity VR bridge (`VR`, `Fixes/VR`) | 27 files | VR lessons (what makes people sick, hand layers, scale) | All of it. Godot has OpenXR built in, but only the game can turn it on cleanly |
| Old 2023 terrain and terrain modes (`WorldGen`) | 15 files | Nothing | Tied to the Unity game's two terrain generations |
| TLD Loader stand-in (`TLDLoaderShim`, `LoaderCompat`, `LoaderRetarget`) | about 1,300 lines plus the compat layer | Nothing | Workshop mods for the Unity game won't run on Godot |

### Other player-facing features

| What | Carries over | Rewrite |
| --- | --- | --- |
| Bug report bundle (Ctrl+Insert, `/bug`), its zip format and privacy rules | Format, privacy rules, what to collect | Collecting it from the new game |
| Replay, cinematic camera | File format ideas, camera maths | Recording and playback hooks |
| Telemetry and the performance overlay | Privacy rules, the counters we found useful | Reading them from Godot |
| Chat, voice, teleport (`/tpa`), hardcore mode, admin | The rules and settings | Hooks, UI, audio capture |
| Server browser and join codes (0.70) | The listing and code rules, what a host advertises | Built on the game's own lobby or matchmaking, if it has one; otherwise on Steam lobbies through the game's Steam layer |
| Mod download from the host at join (0.70: Official mods from our catalog, Third Party ones asked first) | The trust rules, the missing-mod list, the download and checks | The folders and the load step; it needs our loader to load mods after the join check |
| The update question (0.70: RevaMP asks the player before updating itself) | All of it: release check, the question, download and checks are engine-free | Where the question is shown, and swapping files the Godot loader holds open |
| Installer, zip layout, Linux launch option (`winhttp` override) | The release flow (zip plus SHA256SUMS) | The install step, which depends on how Godot mods load |
| Websites ([websites](https://github.com/TLD-RevaMP/websites)) | All of it | Pages for the Godot work when there is something to show |
| Docs | As design history and rules | Player docs for the new game |

### Tools and tests

| What | Carries over | Rewrite |
| --- | --- | --- |
| Test bench admission (`tld-admit`), launch guard, test prefixes, privacy scan | Most of it: it guards the machine, not the game | Launch lines for the new game |
| Dev bridge (`TLDRevamp.Dev`, about 23,000 lines) and the more than 300 scripts in `tools/` that drive the game | The test cases as written down: what to check, which bugs came back | The bridge and the scripts |
| Unit tests (`tools/unit`, .NET 10) | The ones for engine-free code | The ones that stub the Unity game |
| Multiplayer simulator (`tools/sim`) | The idea and the virtual network | The stubs: they are generated from the Unity game's DLLs |
| Bench tools (`mpbench`, `loadbench`, `drivebench`) | The method and the numbers to beat | The game side |

## Our mods (TLD-Mods)

All of these are BepInEx 5 plugins for the Unity beta. None runs on Godot as it is.

| Mod | What could carry over | What has to be redone |
| --- | --- | --- |
| HeadUnit | Screens and their state, station list, queue logic, the multiplayer records | Drawing, audio, video. Godot 4's built-in video player plays only Ogg Theora, so video needs conversion or a native extension |
| TvBrowser | The browser host process (a separate native program) and its shared-memory picture feed; page and queue logic | The game side: texture upload, input, sound |
| CarTrailer | The idea and the multiplayer records | All of it: it is built from the Unity game's own trailer at run time |
| TrailerHitches | The idea | All of it |
| RoadEnd | The idea and the distance rule | All of it: it hooks the Unity road generator |
| TerrainChoice | Nothing | It picks between the Unity game's terrains. Not ported (decided) |
| A terrain mod in development | Nothing | Built on the Unity game's terrain. Not ported (decided). The developer's Godot terrain tests already have biomes |
| BusGut, MountAnything, CarEditor | The ideas, the CarEditor panel layout | All of it |
| Maintenance (not released) | The wear model and its numbers | All of it |
| RayTrace | Nothing. It is not maintained | Not ported (decided) |

## Catalog mods by other authors

The catalog also lists mods that live in their authors' own repositories. Whether and how those come to the Godot
game is their authors' call. What we owe them is a clear, early description of the new mod API and catalog, so
they can plan.

## Workshop mods

RevaMP runs most Steam Workshop mods made for the TLD Loader through its compat layer. That layer is Unity-only.
Workshop mods for the Unity game will not run on the Godot game, through RevaMP or otherwise, unless the
developers or the community build something new for it.
