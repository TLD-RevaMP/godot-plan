# 1. What we know about the Godot version

Checked on 2026-12-13; the date below added 2026-12-19. The game's developer (Genesz) has **not announced** the Godot version through an official
channel: there is no Steam news post, no patch note and no Steam branch for it. Almost everything the developer has
said about it is in their own replies on the game's Steam forum, in April and May 2026, and in test videos on their
personal YouTube channel.

Each line below says where it comes from. **Fact** means the developer said or showed it, or Steam's own data
shows it. **Second-hand** means someone else relays it. **Guess** means our own or the community's reading.

Letters in brackets point to the [sources](#sources) at the end.

## The answers, in short

| Question | What we know |
| --- | --- |
| When does it come out? | **"December 25"**, on a picture the official YouTube channel posted on 2026-12-18, with no words around it [M]. It doesn't say what comes out or name the engine |
| Does the Unity version keep working? | **Not said** |
| Do saves carry over? | **Not said** |
| Multiplayer? | **Likely planned, not promised.** Easier multiplayer and VR are among the developer's reasons for Godot |
| Mod support? | **Nothing said** |
| Godot 3 or 4? GDScript or C#? | **Not said.** Almost certainly Godot 4 (guess, see below). Language unknown |

## Details

### It is a full remake, and it is the same game

- **Fact** [B, 2026-05-06]: the rewrite covers all of the code. The developer tried rewriting parts, then started again from
  nothing in a different engine.
- **Fact** [A, 2026-04-27]: the developer calls it an update to the game, and said their other game, Poly Roam, would likely get
  a main-branch update first, because The Long Drive is being remade.
- **Second-hand** [D, 2026-06-09]: a forum user quotes a Discord message (2026-05-12, by someone we could not
  identify) saying it won't be a sequel but a free update.

### Release timing

- **Fact** [A, 2026-04-26]: the developer will show progress once there is enough to show.
- **Fact** [A, 2026-04-27]: a test for The Long Drive could come soon, or maybe not soon enough.
- **Fact** [F]: the developer's personal channel (GK Genesz) has Godot tests: inverse kinematics (about May 2026), terrain
  generation with biomes (2026-10-16), terrain with levels of detail (2026-10-20), and terrain generation on
  several threads (2026-10-20). None of them is labelled as The Long Drive.
- **Fact** [G, 2026-12-09]: the game's official YouTube channel posted a screenshot (desert, van, bicycle, brick
  house) without a caption. It does not say which engine.
- **Fact** [M, 2026-12-18]: the official YouTube channel posted a picture with "DECEMBER 25" written in clouds
  over a desert, a railway, a bicycle and a man in a red shirt, without a caption. The maintainer says the date is on the
  game's Discord too (we haven't read it there). The post doesn't say what comes out that day or name the engine.
  No Steam news post or Steam branch has it yet (read 2026-12-19) [I, J].
- **Second-hand** [N, 2026-12-24]: the maintainer says the developer said the Godot version comes on a **separate Steam
  branch**, not the main one. We haven't seen the developer's words. As of 2026-12-25 morning Steam's branch data shows no
  new branch: the beta is still build 16539689 and the default branch still the 2023 build [J].
- **Outdated** [D, 2026-06-09]: forum users guessed at least a year and a half from then.

### The Unity version

- **Fact** [J, read 2026-12-13]: the default Steam branch is still the 2023-05-02 build. The beta branch, which
  RevaMP runs on, was last updated 2024-11-26 (V2024.11.26b_test). No branch is a Godot build.
- **Fact** [A, 2026-04-25]: the developer never copied the beta's fixes to the default branch because it "will be replaced
  anyway", and said the beta work will now be thrown away too. We read this as: the Godot version replaces both.
- **Fact** [I, 2025-07-03]: the last Steam news post, titled "Game Abandoned?", answers "No."
- **Not found**: anything about keeping a Unity branch after the Godot version comes out. If the Godot version comes on a
  branch of its own [N], the Unity builds stay where they are (our reading, not the developer's words).
- **Ours** (2026-12-19): RevaMP's player guide for keeping the Unity game, `docs/KEEP-UNITY.md` in the RevaMP
  repository.

### Saves

- **Not found** for the Godot version.
- **Fact** [I, 2024-11-10]: a beta update already broke old saves and saved cars once.

### Multiplayer

- **Fact** [A, 2026-04-27]: one of the developer's reasons for Godot is that multiplayer, and VR even more, need much less
  work there than in Unity. That is not a promise of multiplayer.
- **Second-hand** [D]: the Discord message relayed on the forum says the rewrite is built with multiplayer in mind.
- **Fact** [I]: the Unity beta already has Steam-lobby multiplayer.

### Mods

- **Not found**: nothing about official mod support, the Steam Workshop, scripting, existing mods or the TLD Loader.
- **Fact** [I, 2024-09-26]: the Unity beta's own notes warned that old saves and mods may stop working in the beta.

### Roads

- **Fact** [A, April 2026]: the plan is still to offer one long continuous road as an option, with forking roads
  as the main design. This matters for our RoadEnd and TerrainChoice mods.

### Engine version and language

- **Not stated.**
- **Guess**: the developer said they already use Godot's new IK (inverse kinematics) system, added a few months before April
  2026 [A]. Godot brought 3D IK back in 4.6 [K]. So the game is very likely on Godot 4.6 or later. We could not
  find anything about GDScript or C#.

### Why Godot

- **Fact** [A, 2026-04-27]: faster to work in for them, free with no account, lightweight, calmer physics, a better
  input system, and less work for multiplayer and VR. It gave them back the drive to work on the game.

### Our own reading (the maintainer, 2026-12-13)

These are our impressions, not the developer's words:

- The screenshots on the game's official YouTube channel look like the Godot version, and look nearly finished.
- A release at least three months away seems likely.
- The maintainer has seen a test with multiplayer in it, running much more smoothly than the Unity multiplayer. We have not
  found it again among the 15 latest videos on the developer's personal channel; the link will be added here.
- Saves from the Unity version will very likely not carry over.
- The maintainer expects the developer to port the car handling from the Unity game, so that players don't find the cars
  unfamiliar (2026-12-14). Next to that, the developer's own words list "calmer physics" among the reasons for
  Godot [A]. Our practice game checks both ways a Godot car can be built
  ([notes/physics-engines-and-own-wheels.md](notes/physics-engines-and-own-wheels.md)).

### Rumours we did not confirm

- A forum thread (2026-11-28) [E] thinks the developer moved to another game. We found nothing to support it.
- A forum user (2026-12-12) [H] says terrain is the only thing made so far, citing a reply by the developer. We did
  not see that reply.

## Where we did not look yet

Steam's forum search limited us partway, so there may be more of the developer's replies. We did not reach X/Twitter, Reddit,
itch.io or the game's Discord. The fandom wiki has nothing on Godot [L]; it still says the game uses Unity.

## How we keep this page current

- Check the sources below about once a month, and when a Steam news post or a new branch appears.
- Add new facts with their date and source. Don't delete old ones; mark them as outdated.
- Don't post guesses as facts, here or anywhere else.

## Sources

- [A] Steam forum thread with the developer's replies, 2026-04-21 to 04-27: <https://steamcommunity.com/app/1017180/discussions/0/805723028181940870/>
- [B] Steam forum thread "Question for Genesz", the developer's reply 2026-05-06: <https://steamcommunity.com/app/1017180/discussions/0/838375696283761947/>
- [D] Steam forum thread "Where are the updates?", 2026-06-09 (relays a 2026-05-12 Discord message): <https://steamcommunity.com/app/1017180/discussions/0/561407384588718510/>
- [E] Steam forum thread, 2026-11-28: <https://steamcommunity.com/app/1017180/discussions/0/573807881774772914/>
- [F] GK Genesz YouTube channel: <https://www.youtube.com/@GKGenesz>
- [G] Official The Long Drive YouTube post, 2026-12-09: <https://youtube.com/post/Ugkx5SggbWCJ_rFgj71vsN2TR6f-RtAHibci>
- [H] Steam forum thread about the YouTube post, 2026-12-09 to 12-12: <https://steamcommunity.com/app/1017180/discussions/0/574934781721144317/>
- [I] Steam news for the game (posts 2024-09-26, 2024-11-10, 2024-11-26, 2025-07-03): <https://api.steampowered.com/ISteamNews/GetNewsForApp/v2/?appid=1017180&count=200&maxlength=0&format=json>
- [J] Steam branch data, read 2026-12-13: <https://api.steamcmd.net/v1/info/1017180>
- [K] Godot blog, IK returns in Godot 4.6: <https://godotengine.org/article/inverse-kinematics-returns-to-godot-4-6/>
- [N] the maintainer, 2026-12-24, relaying what the developer said (where and in which words not recorded here)
- [M] Official The Long Drive YouTube post, 2026-12-18 ("DECEMBER 25"): <https://www.youtube.com/post/UgkxcZ3qTEgCSPi_JogPGhgHVDhvOpmDdO0_>
- [L] The Long Drive fandom wiki, pages "The Long Drive" and "Updates", read 2026-12-13 through its API
