# Hub icon design

The mark is an arched doorway lit from inside, on a night-blue ground: home as the place where the light is on. It replaces the earlier sea-glass bitmap for the iOS 27 redesign. It is drawn the way the system icons are: one front-facing object, centred on the grid with bold mass (the arch is about 60% of the canvas tall and 42% wide, set slightly above centre), clean geometry with no thin lines, and the depth left to Icon Composer rather than painted in.

Everything is generated from `icon/hub_icon.py` (standard library only):

- `Hub/Resources/AppIcon.icon`: a deep-blue to blue-violet ground (deeper in dark); the arch frame as one U-shaped glass piece; the opening filled with light running from warm white at the head through amber to orange at the sill; a soft, low glow under the sill that is hidden when tinted. In tinted and clear the frame and the light separate by grey value.

The launch screen used to show the doorway on its ground; since 29 Nov 2026 it is a plain colour (`LaunchBackground`, the grouped background Summary first draws), so the generator no longer writes launch assets.

Three variants of the doorway are in the generator: **Open** (shipped: the archway full of light), **Ajar** (a door leaf nearly closed, light from the gap at its edge) and **Fanlight** (a transom bar splitting a fanlight from the door). Open was chosen because it keeps the most light and the simplest silhouette at 29 pt; Ajar's light shrinks to a sliver there and Fanlight's bar thins to a hairline. Switching is the `SHIPPED_CONCEPT` constant.

```sh
python3 Design/icon/hub_icon.py                                         # rebuild the shipped icon
python3 Design/icon/preview.py /path/to/previews --readme docs/images   # variant sheets and README renders
```

This is original Hub artwork, not an Apple-designed or Apple-endorsed icon.
