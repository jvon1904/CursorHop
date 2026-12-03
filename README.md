# CursorHop

A menu bar app that moves the cursor to the same spot on your next display. When it moves, the new display gets a short border flash and a ring that closes in on the cursor. Both are lime green unless you pick another color.

## Use

- Press **⌃⌥⌘Space** to hop. Displays go in order from left to right, then top to bottom, and wrap around.
- Add **Shift** (**⌃⌥⇧⌘Space**) to hop the other way. If your shortcut already uses Shift, leave Shift off to hop back.
- The menu bar icon (a cursor with rays) has:
  - **Hop to Next Display** and **Hop to Previous Display**
  - **Change Shortcut…** to pick a new hotkey
  - **Color** to pick the flash color. Choosing one shows a preview.
  - **Focus Window Under Cursor** (on by default) to make the window the cursor lands on the active one
  - **Open at Login** to start CursorHop when you log in
  - **Quit**
- `CursorHop --once` hops one time and quits. Add `--reverse` to hop the other way. Use it from scripts, Shortcuts or a Stream Deck.

If two displays are different sizes, the cursor keeps its relative position. For example, 25% from the left edge stays 25% from the left edge.

Moving the cursor needs no special permission. **Focus Window Under Cursor** needs Accessibility permission. Turn it on in System Settings → Privacy & Security → Accessibility. If the cursor lands on the empty desktop, focus stays where it was.

Each build has a new signature, so macOS forgets the permission after a rebuild. `./build.sh install` clears the old entry so macOS asks again.

## Build

```sh
./build.sh           # builds build/CursorHop.app
./build.sh install   # also copies it to ~/Applications and opens it
```

You need the Xcode command line tools and macOS 14 or later.
