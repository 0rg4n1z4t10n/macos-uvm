# The start page that shut the VM down (28 December)

"The whole recovery" ended after 4 seconds, on 27.3.1 and 11.7.11 alike.

- **Who did it.** Recovery Springboard, Apple's own start page. It opens Recovery Assistant from `/System/Installation/CDIS`, the folder that we leave out of the system disk. When that fails, it says "Nil task after KRA exited" and shuts the system down.
  Two ways led to the same answer on one evening: the session's log on the Mac, and `rig/recovery-facts.py`, which reads on Linux which method of a program names which text. Nothing of Apple's runs for that.
- **The folder can come back without touching the disk:** a volume in memory over `/System`, mounted so that what lies below still shows (`mount -t tmpfs -o union`), with a link to the disk of recovery's screens. Then the page stays up.
- **Then comes a page that we leave alone.** Recovery Assistant asks Apple whether the Mac is activated and stops at "Failed to create activation request". That check protects stolen Macs. So the window offers recovery's apps and screens one by one, says why the whole isn't there, and the page stays on the list of what's broken.
