# See-through title bars, and new tabs that end Terminal

2026-12-25, boot tests 0.0.11 to 0.0.14.

- **Seen:** title bars without background or title. Disk Utility showed only its buttons. Cmd+T ended Terminal in `CA::Layer::set_sublayers`.
- **First cause, blurred parts:** they need the graphics card at its newest level, which only draws when the card runs in a process of its own
  (`frames=1,enableProcessIsolation=1,deviceFeatureLevel=0`). With it the bars were blurred, but had no color, and Cmd+T still ended Terminal (0.0.13).
- **Second cause, the look:** recovery has the drawings of the dark look only. Programs got the light one, found no files and drew nothing.
- **Didn't work:** the setting `AppleInterfaceStyle`, as a default or as an argument; Terminal's own dark profile.
- **Cure:** one call to the window server, `SLSSetAppearanceThemeLegacy(1)`, before the first app starts. Every later program then gets the dark look.
- **Proof:** a test program with tabs ended the same way in the light look on a GitHub Mac, so the crash wasn't Terminal's. On the M5 Max in 0.0.14, bars, titles
  and Cmd+T were right ("It's perfect"). In the remote session Disk Utility, Startup Disk and RepairAssistant drew right too; RepairAssistant had
  crashed in the light look.
- **Open:** a light look needs files from a full system. A base made from the Mac's own system would have them.
