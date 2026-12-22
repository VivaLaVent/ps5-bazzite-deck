# MangoHud

Bazzite's MangoHud (Terra's `terra-mangohud`) with one change, for the performance overlay in Game Mode and on the desktop:

- `0001`: Terra's own patch, one overlay frame per game frame (from its package, terrapkg/packages)
- `0002`: the fan's duty in percent when there is no speed sensor. The PS5 has none that we know of, so the fan read 0%.

Only `mangoapp` and the two 64-bit libraries are replaced; 32-bit programs keep Bazzite's. When the base image has
another MangoHud version than `pins.env`, nothing is replaced and the build warns: the fan reads 0% until `pins.env` and
the patches move to that version. Compare `0001` with Terra's package then, and drop `0002` once MangoHud has it.
