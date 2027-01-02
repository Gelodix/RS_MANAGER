# RS_MANAGER

A CC program that use CC: Advanced peripherals and its RS Bridge to enhance a Refined Storage network.

Futures versions will add a Create support (sequenced assembly and mechanical crafters) and a pocket computer remote.

## Features (0.1.0)

- Keep a minimum stock per item: when the stock goes under `min`, RS Manager ask Refined Storage to craft up to `max`.
- Stock rules can be edited from the computer screen and are saved in `stock.cfg`.
- Each rule shows its live stock and state: crafting, waiting after a failure, missing pattern, network offline...
- Clicking the state of a failed rule shows why it failed.
- Failed crafts are retried after a set delay and stop after a few attemps to avoid to spam the network.

## Requirements

Minecraft 1.21.1 with NeoForge and the following mods:

|Mod|Version|
|---|---|
|CC: Tweaked| 1.122.0|
|Advanced Peripherals|0.8.2a|
|Refined Storage|2.0.9|

You also need an Advanced computer for colors and mouse (The UI is made for its 51 X 19 screen). And an RS Bridge connected to the network, next to the computer or connected via wired modem.

The installer also installs [HTMLUA](https://github.com/Gelodix/HTMLUA) 0.5.0 or newer and [Basalt 2.5](https://github.com/Pyroxenium/Basalt2/tree/basalt2.5).

## Installation

Run the following command on the computer:

```
wget run https://github.com/Gelodix/RS_MANAGER/releases/latest/download/install.lua
```

The installer asks before installing a missing dependency. Add `yes` at the end to answer yes to every question.

|Command|Effect|
|---|---|
|`install update`| update RS Manager to the last version if a newer release exists, and installs a missing dependency |
|`install 0.1.0`| Installs a given version|
|`install source`| Installs the readable sources instead of the minified version|
|`install yes` / `install no`| answers the dependency questions by itself|

`settings.cfg`, `stock.cfg` and `rsmanager.log` are never replaced after an update.

To start RS Manage when the computer boots, create a `startup.lua` file at the root with the following line inside:

```lua
shell.run("rs_manager")
```

## Usage

Run `rs_manager` if you didn't create a startup file.
The stock page show one line per rule with the following columns:

|Column|Description|
|---|---|
|Item|The item shown with readable name|
|Min|The minimal stock, under this amount, a craft to reach `Max` is started|
|Max|The craft bring the stock back to this amount|
|Stock|Shows the current stock for that item in the network(`?` when unknown)|
|State|Shows the state of the rule. You can click it to see the reason|
|On|When unchecked, the rule is kept but won't be processed on tick|

- **Add a rule:** click the **+ Add** button in the bottom left or press the Insert key, then type the item id(like `minecraft:iron_ingot`), and its min and max.
- **Edit a value:** click the cell of the value to edit it
- **Remove a rule:** click twice on the **X** on the right on the row or press the Delete key twice.
- **Filter the rules:** type words in the filter input above the table
- **Sort the rules:** click a column title

The item must have a pattern in the network, RS Manager can't create recipes.

### Rule states

|State|Description|
|---|---|
|`ok`|The row stock is above its min|
|`craft`|A craft in running for the item|
|`waiting`|The last craft failed, it will try again in a few seconds|
|`error`|The craft failled to much times in a row. RS Manager stop trying to craft it|
|`no patt`|No pattern is available in the RS network for that item|
|`offline`|The bridge or the network can not be reached|
|`disab.`|The rule is switched off, it won't be processed|
|`invalid`|The rule read from `stock.cfg` is wrong, fix it in the table|
|`-`|No checked yet|

States are keept in memory only, restarting RS Manager will clear the `error` states.

## Configuration

`settings.cfg` is optional. Any missing value will takes its default:

```lua
{
    bridge = "rs_bridge_0" --optional, will use the first found brigde without it
    stock = {
        interval = 10, -- time in seconds between two stock checks
        retryDelay = 60, -- time in seconds before trying again to craft an item
        maxFailures = 5 -- max number of attempt before setting a rule state to "error"
    },
    log = {path = "rsmanager.log", maxLines = 200},
    files = {stock = "stock.cfg"}
}
```

The rules are saved by the interface in `stock.cfg`

```lua
{
    ["minecraft:iron_ingot"] = {min = 1536, max = 2048, enabled = true}
}
```

If `stock.cfg` can't be read, RS Manager will not start to avoid to replace it. Fix or the delete the file to be able to start it again.

## Troubleshooting

- **"rs module initialization failed"**: no RS Bridge was found. Check that the bridge touch the computer or is connected through a wired modem(right-click the modem to enable it), or set the `bridge` in `settings.cfg`
- **An item stays `craft` while nothing happens**: check the crafting monitor or Refined Storage, a craft started by a player also shows `craft`
- **Something else**: read `rsmanager.log` with `edit rsmanager.log`, or reinstall with `install source` to get the error message that points the right line.