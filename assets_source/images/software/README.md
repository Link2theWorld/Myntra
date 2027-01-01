# Software icons Myntra drew

The 17 pictures here are the originals of the icons of the same name in `assets/images/software`. Each shows what its
program does, never the mark its maker uses. They are full squares without rounded corners, 1024 pixels wide.

## Exporting

```bash
dart tool/generate_software_icons.dart
```

The script cuts every `.webp` here to the rounded tile the other icons of the list have, scales it to 128 pixels and
writes it to `assets/images/software`. It needs `dwebp` and `cwebp` (libwebp) and `rsvg-convert` (librsvg) on `PATH`.

## Redrawing one

The pictures come from the image generation of Codex (`codex exec`). Send the style below, then the subject of the
icon, and attach the picture of another icon of the set with this line, so the style holds:

```text
The attached picture is another icon from the same set. Match its style, line weight, symbol size, shadow and
finish. Do not copy its subject or its colours.
```

Scale the result to 1024 pixels and save it over the original, then export:

```bash
cwebp -resize 1024 1024 -q 90 -m 6 -sharp_yuv new.png -o assets_source/images/software/<id>.webp
```

Look at it at 128, 40 and 16 pixels, on white and on near-black, next to the rest of the set before keeping it. The
bottom of the background must not get so dark that the tile melts into the dark theme.

## Style

```text
Generate one image with your built-in image generation tool, then stop. Do not write code, do not run shell
commands, do not edit files.

Format: a square 1024x1024 app icon picture. The background fills the whole square right into all four corners: no
rounded corners, no border, no frame, no margin, no transparency.
Style, the same for the whole icon set: clean flat vector look, simple geometric shapes, thick softly rounded forms,
one bold symbol in the centre that takes up about two thirds of the width, pure white as the main colour of the
symbol with exactly one accent colour, a smooth two-tone background gradient that is lighter at the top and darker
at the bottom, and only a faint soft shadow under the symbol. It has to stay readable when shrunk to 24 pixels, so
use few parts, no thin lines, no texture, no gloss, no 3D render.
Never include letters, numbers, words, watermarks, or the logo or mascot of any real product.
```

## Subjects

### Cheat Engine (`cheatengine`)

```text
Subject: changing the values inside a game. A white game controller seen from the front, with a direction pad on its
left side and two round buttons on its right side, in the lower two thirds of the symbol. Above it, as wide as the
controller, one horizontal settings slider: a thick rounded track whose left three quarters are filled with yellow
and whose right quarter is dark wine, with a large round white knob sitting exactly where the two colours meet.
Background: hot pink, from #FF7AB8 at the top to #B8145F at the bottom. Accent: yellow #FFE04D for the filled part
of the slider; the direction pad and the buttons are deep wine #5C0A33.
```

### Clash Mi (`clashmi`)

```text
Subject: a proxy on a phone that sends traffic down different routes by rule. One white upright smartphone with a
dark teal screen, and on the screen a thick route line that starts at the bottom and forks into two arrows pointing
up-left and up-right, like a letter Y made of arrows.
Background: fresh teal, from #2CCFB8 at the top to #0B7A80 at the bottom. Accent: pale yellow #FFE08A for the
forking arrows.
```

### Clash Party (`clashparty`)

```text
Subject: a control panel for choosing between several routes. A white signpost: one thick upright post with a round
top and three chunky direction boards with arrow-shaped ends, the top board pointing right, the middle board
pointing left, the bottom board pointing right.
Background: violet to purple, from #C77DFF at the top to #6A2FC0 at the bottom. Accent: warm yellow #FFD34D for the
middle board only, the other two boards are white.
```

### Clash Verge (`clashverge`)

```text
Subject: traffic split by rules on the way out. A white road seen from above in a flat map style: one very wide road
comes up from the bottom edge of the symbol and forks into two wide curved branches, left and right, with a dashed
centre line in the accent colour. Nothing else, no arrows, no signs.
Background: grass green, from #57D07A at the top to #14804A at the bottom. Accent: orange #FF9F1C for the dashed
centre line, drawn thick.
```

### FlClash (`flclash`)

```text
Subject: switching connections between networks. Two thick curved arrows that swap places and cross each other once
in the middle, like the shuffle button of a music player, both pointing right, one white and one in the accent
colour, with a clear gap where one passes over the other.
Background: sky blue, from #5CC0FF at the top to #1B66E5 at the bottom. Accent: pale ice yellow #FFE873 for the
second arrow.
```

### Hiddify (`hiddify`)

```text
Subject: staying unseen. One closed eye, placed exactly in the middle of the square: a very thick curved eyelid
line, like a gentle smile, with five short thick rounded eyelashes pointing down and outward. In the empty space
above the eyelid, at the upper right, one four-pointed sparkle star, medium sized. The eye and the star together are
centred both ways.
Background: indigo, from #7566F0 at the top to #3324A0 at the bottom, clearly blue-violet and not black at the
bottom. Accent: soft lilac #D9CCFF for the star.
```

### OpenSpeedy (`openspeedy`)

```text
Subject: making time in a game run faster. A white stopwatch with a thick round rim, a crown button on top, a pale
face, and inside the face a fast-forward sign made of two solid triangles side by side pointing right.
Background: hot orange, from #FFB03A at the top to #EE5A1A at the bottom. Accent: dark brown-red #8A2A0A for the two
triangles.
```

### OpenVPN (`openvpn`)

Its maker's mark is a keyhole in a ring, so keep arches, tunnels, locks and keyholes out of this one.

```text
Subject: a private passage out of sight. A chunky white submarine seen from the side, facing right, with a rounded
cigar-shaped hull, a short rounded conning tower on top with one thick periscope bent to the right, and a small
thick propeller fin at the back. Three large round portholes in a row on the hull. Nothing else: no water line, no
waves, no bubbles, no arch, no circle around it.
Background: lavender violet, from #A794FF at the top to #4B35C8 at the bottom. Accent: mint green #7CF0C4 for the
three portholes.
```

### RustDesk (`rustdesk`)

```text
Subject: remote control of another computer. A wide white desktop monitor on a short stand, its screen filled with a
bright cyan, and one large white mouse pointer arrow with a thick dark outline overlapping the lower right corner of
the screen. The whole symbol takes up two thirds of the width, with generous empty space around it.
Background: slate blue-grey, from #8296B3 at the top to #3E506D at the bottom, clearly grey-blue and not black at
the bottom. Accent: bright cyan #4DD8F0 for the screen.
```

### Sandboxie (`sandboxie`)

```text
Subject: running a program sealed off from the rest of the computer. A tall glass dome, drawn as a very thick white
outline with a small round knob on top, standing on a thick white base. Inside the dome, filling most of its width,
one app window: a white rounded rectangle with a thick coral title bar that carries three round white dots at its
left end. The space inside the dome around the window is a darker teal, so the window stands out.
Background: aqua, from #6FE0E8 at the top to #1592B5 at the bottom. Accent: coral red #FF6B57 for the title bar; the
inside of the dome is deep teal #0C5F78.
```

### Shadowsocks (`shadowsocks`)

```text
Subject: a light encrypted tunnel. One big chunky key laid diagonally, its round bow at the upper left and two
square teeth at the lower right, casting one long flat diagonal shadow toward the lower right corner in a darker
shade of the background.
Background: plum, from #B0588F at the top to #4C1A48 at the bottom. Accent: golden yellow #FFC94A for a ring around
the hole in the bow of the key.
```

### sing-box (`singbox`)

```text
Subject: one tool that fits every kind of connection. A chunky electric plug laid on the diagonal: a white rounded
plug body in the middle, two short thick prongs pointing to the upper right, and a thick white cable that leaves the
body and runs in a smooth S curve to the lower left. One thick band across the plug body in the accent colour. No
dots, no face, no lightning bolt, no socket.
Background: lime green, from #B6DB3F at the top to #5C9412 at the bottom. Accent: dark olive #2F4A0A for the band;
the prongs are white.
```

### v2rayN (`v2rayn`)

```text
Subject: relaying a signal across a long distance. A white communication satellite tilted to the right: a rounded
box body in the middle, one solar panel on each side made of two blocks, a small dish at the lower left, and two
thick signal arcs coming out of the dish.
Background: strong royal blue, from #5A76E8 at the top to #1E2F92 at the bottom, clearly blue and not black at the
bottom. Accent: bright sky blue #8AD6FF for the solar panels.
```

### V2rayU (`v2rayu`)

```text
Subject: carrying traffic across to the other side. A white suspension bridge seen from the side: two tall towers,
one thick curved main cable from tower to tower and down to both ends, a few thick vertical hangers, and one thick
deck, above two simple wave lines.
Background: sunset coral, from #FFA58A at the top to #D93A63 at the bottom. Accent: deep wine red #7A1238 for the
two wave lines.
```

### VirtualBox (`virtualbox`)

```text
Subject: one computer running inside another. A large white desktop computer monitor on a stand, and on its screen a
second, smaller complete desktop monitor on its own stand, centred, clearly the same shape as the big one. No mouse
pointer, no windows, no menu.
Background: amber yellow, from #FFD24A at the top to #F08A0C at the bottom. Accent: dark brown #4A2A08 for the
screen of the large monitor; the small monitor is white with an amber screen.
```

### Wireshark (`wireshark`)

```text
Subject: looking closely at network traffic. A large white magnifying glass with a thick handle toward the lower
right; inside its lens a dark round field with one thick bright pulse line, like a heartbeat trace, running from
left to right.
Background: emerald green-blue, from #3FA58C at the top to #12604F at the bottom, clearly green and not black at the
bottom. Accent: neon mint #6BFFBC for the pulse line; the lens field is very dark green #06302A.
```

### ZeroTier (`zerotier`)

```text
Subject: computers far apart joined into one local network over the internet. A big white rounded cloud, and hanging
from it on three short thick straight lines, three equal rounded square devices in a row.
Background: cool steel blue-grey, from #A9BCD6 at the top to #47618A at the bottom. Accent: bright orange #FF8A2B
for the three devices.
```
