# Bundled plugins

InfoManager ships copies of two Ashita v4 plugins so they work without a separate download.
Both are by **SQLCommit** and are free and open source under the MIT License. All credit for
them goes to their author; InfoManager only installs, loads and sends commands to them.

| File | Plugin | Source and releases | License |
| :--- | :--- | :--- | :--- |
| `truefont.dll` | **TrueFont**: draws FFXI's own text with TrueType fonts you choose | https://github.com/SQLCommit/TrueFont | [LICENSE-TrueFont.txt](LICENSE-TrueFont.txt), [notices](THIRD_PARTY_NOTICES-TrueFont.md) |
| `truefps.dll` | **TrueFPS**: high frame rates at normal game speed, faster cutscenes | https://github.com/SQLCommit/TrueFPS | [LICENSE-TrueFPS.txt](LICENSE-TrueFPS.txt), [notices](THIRD_PARTY_NOTICES-TrueFPS.md) |

TrueFont contains FreeType: portions of this software are copyright © 2026 The FreeType Project
(https://freetype.org). All rights reserved. TrueFont is based in part on the work of the FreeType
Team, used under the FreeType License ([FreeType-FTL.txt](FreeType-FTL.txt)).

The DLLs are built for Ashita plugin interface 4.30. If your Ashita is a different version, get the
matching release from the links above. To update, replace the DLL here (or in Ashita's own
`plugins` folder) with a newer release.

## How InfoManager uses them

- Settings > **TrueFont**: "Use TrueFont" copies `truefont.dll` into Ashita's `plugins` folder if it
  isn't there and loads it; unticking unloads it. Buttons for its settings, on/off, rebuild and rescan.
- Settings > **TrueFPS**: install the bundled copy, load/unload, frame limit, cutscene speed and more.
