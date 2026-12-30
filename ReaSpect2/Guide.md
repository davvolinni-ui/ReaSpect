# ReaSpect 2.1.0

ReaSpect 2 puts Track, Event and Mixer controls in a single dockable inspector for REAPER.

## Install through ReaPack

Requires REAPER 6.8 or later, ReaPack and ReaImGui. Read EULA.md before use.

1. In REAPER, choose **Extensions → ReaPack → Import repositories**. If you already imported ReaSpect, skip this step.

   `https://raw.githubusercontent.com/davvolinni-ui/ReaSpect/main/index.xml`

2. Choose **Extensions → ReaPack → Synchronize packages**.
3. Open **Browse packages**, search for **ReaSpect2**, select **ReaSpect2 - Track and Event inspector** for installation and click **Apply**. Install ReaImGui too if needed and restart REAPER after installing the extension.
4. In **Actions → Show action list → Main**, run **ReaSpect2.lua**.

Close the inspector before updating. ReaSpect 2 retains preview preferences and project pins. If you installed a preview manually, remove its old action from the Action List to avoid duplicates. The original ReaSpect package is separate. Run one inspector at a time.

## Master meter and FX

Right-click the master meter to open the FX chain or choose parameters to pin. Save the REAPER project to retain pins. The master meter settings submenu uses SWS for direct LUFS and RMS changes. Without SWS, use the native master meter settings.

Drag a pin horizontally or scroll over it. Supported gain controls use 1 dB wheel steps. Shift gives finer steps and Ctrl gives larger steps. Ctrl-click for exact entry. When a plugin cannot expose a usable dB scale, the editor uses normalized percentages. Double-click a slider to restore its saved value. Right-click to update the default, reset or unpin. Click a bypass or on/off switch to toggle it.

Pinned controls follow REAPER automation. Active envelopes in Trim/Read or Read protect the parameter from manual edits. Armed Touch, Latch and Write envelopes can record edits during playback. Check the automation mode before working live.

## Remember last selection

Click the track number or name to select that track in REAPER. Click the event badge or name to select the inspected events and their track. Ctrl-click toggles membership without clearing other selections. Removing an event leaves its track selected. Double-click a name to rename it.

This setting is on by default. Clearing the arrange selection keeps the focused track and first inspected event editable. Selecting another track updates Track and Mixer while Event keeps its target. Selecting a new event focuses its track. Deleting a remembered target clears it. Switching projects drops both remembered targets.

## Track and Event colors

The logo and toolbar use the Graphite theme accent. Track tabs and switches follow the track. Event previews, fade controls and dials follow the event. Expanded sections use a small accent marker. Loop and Preserve pitch use green, Lock uses white, Mute and warnings use amber, and the armed indicator uses red. Solid underlines indicate active flags and segmented lines indicate mixed flags.


Track follows the focused track. Event follows the media item, falling back to its track. Click the Event header swatch to color the inspected items. Right-click and choose Use track color to clear their custom colors. Individual take colors are preserved, so REAPER can still show a take override in Arrange. Mixed event colors have a striped swatch. Accents on uncolored tracks are neutral and dark colors are lightened for contrast.

## Event controls

Click the small curve beside a fade time to open its shape presets and curvature settings. The controls share a row whenever space allows. Use Tune, Timing and Source to toggle details one group at a time. Normalize and Reverse sit below Event FX when space allows and stay pinned in compact layouts with room for the action row.

The Windows default typeface uses Segoe UI Semibold where available. User-selected fonts take priority. Custom button faces and icons use PNG assets built from SVG masters. Native widgets and live curve plots are drawn by ReaImGui.

## Performance and action feedback

The Track and Mixer input pickers share a device list. Device counts and track width invalidate it immediately, and changed names refresh within half a second while active. JS gain-reduction readout discovery is cached while readings stay live. The track media badge checks up to 128 items per frame, so it can take a moment on large tracks. Hidden mixer and rack-only transport transitions preserve native peak holds.

If a queued action loses its track, item or take, a temporary notice replaces the toolbar logo. Hover for details or click to dismiss. Failed icon assignments report the affected track numbers. Layout and theme preferences remain unchanged.

## Layout and settings

Narrow docks use shorter labels and event badges. Hover for the full text. Hover the track name or number to check whether the inspector is following an event outside REAPER’s track selection. When space is tight, the FX parameters header carries the setup instructions. When the four audio dials no longer fit comfortably, Gain, Pan, Pitch and Rate appear as filled rectangles. Drag horizontally, hold Alt for fine adjustment, use the wheel, or double-click to reset. Hover or drag to see the value on the right or Ctrl-click to open the numeric editor. The mixer strip narrows to leave more space for FX and sends.

Open the three-dot menu → Layout. The Master meter list includes Off and four positions. Behavior groups selection memory, wheel protection and the piano roll editor. Choose Track, Event or Mixer to give that panel more room. Presets show all three panels. Select an event to see its share of the split. When space is tight, panel minimums still apply.

Save current layout stores one favorite across sessions, including panel visibility, mixer mode and divider proportions. Update saved layout overwrites that favorite. Reset layout restores the 27/35/38 split and shows all panels. Restore previous layout swaps back to the layout before the last preset, reset, load or settings change. Dock location, fonts and theme are independent.

Appearance contains scale, theme and inspector palette. Track colors contains project color rules. Text controls typography.

## Audio fades

Select a single audio event. Drag either top handle horizontally to set the fade duration in REAPER. Alt gives ten times finer adjustment. Right-click a manual handle to clear it. A bar marks a side controlled by an automatic crossfade. When handles meet, the fade-out grip moves down.

Events longer than eight seconds show a local edge during a drag. Hold Shift when starting to use the entire event. Click either curve button for seven visual presets. Curve and S curve use the REAPER 7.81+ parameters. Drag or type either value between −1 and +1. Automatic sides are read-only. Legacy shapes use REAPER’s translated parameters on current hosts and can differ slightly from the original audio. The waveform shows source peaks with gain curves overlaid. If the source cannot be mapped to the event, the handles use the event time grid without peaks.

## Event inspector

Select one audio event for a source peak overview. Loop extensions use the event time grid. Sections, reverse wrappers, stretch markers and missing peaks can prevent display. Fades and gain are excluded. Manual fade times remain editable. Sides with automatic crossfades show the automatic length.

MIDI shows the take note range before playback transpose and looping. Dense takes use a sample. Mixed selections have a switch for subset edits. Position, Length, End, Snap offset, timebase and flags apply to all inspected events. The tempo buttons affect only the displayed audio or MIDI subset. Double-click the event header to rename the active take. Tune contains semitones, fine tuning, Preserve pitch and algorithm controls. Normalize and Reverse apply to the inspected audio events.

## Track inspector

Input offers direct monitor choices, with a dropdown in narrow docks. Route opens native routing from the summary. Folder role is on Route. Expand Pan settings for pan mode and law. Auto contains automation mode, envelopes and the exposed FX parameter count. Tools has separate Timing and Placement & lanes sections, Freeze & render, icons, grouping and notes. Choosing a stem format renders and mutes originals.

A note icon opens existing track notes. Hover over the automation icon in the Track header to identify Touch, Write, Latch or Latch Preview.

Open the track swatch menu to change the selected tracks’ colors, inheritance and assigned roles. Choose Track color settings for project rules, palettes, editing roles, preview and results.

## Focus mode

Right-click **Track**, **Event** or **Mixer** in the toolbar to give that panel the available inspector space. An underline marks the focused button. The Master meter keeps its configured position when enabled and space permits.

- Right-click another button to switch panels. Right-click the underlined button again to restore the original layout. **Escape** also restores it when the inspector has keyboard focus and no editor or popup is active.
- Left-click exits focus and applies the usual visibility toggle or Mixer mode change. Use right-click to return without changing the split.
- Click a heading to fold or reopen its controls. Focus uses temporary section choices, so your normal Track tab and Event sections are preserved. Changes you make to tracks and events still apply to the project.

**Track** shows Input, Routing, Automation and Tools together. Pan settings start open. FX parameters open when controls are assigned. Under Tools, Timing opens for an active playback offset and Notes opens for existing text. Other tools start folded.

**Event** shows Timing, Source and Event FX when available. Audio events also show Tuning. Each group opens independently.

**Mixer** shows the full channel strip even if the normal layout uses FX / Sends only. The rack appears when the panel is wide enough.

## Mixer

Use the FX rack header for the track chain and bypass. The Sends header shows routing state. Click it for routing, right-click for the native menu, or click + to add a send. When the side rack no longer fits, the channel strip stays visible and the rack hides automatically. FX includes chain bypass and Sends includes receives. Left-click Mixer to cycle through Mixer + FX / Sends, FX / Sends only and hidden. You can also choose a mode in Layout.

At the smallest widths, hover the track tabs and audio action icons for their names. The automation dropdown uses the whole row. The track name moves to its own row when shortcuts need the space. Floating windows have a 160-pixel minimum width. REAPER controls dock width.

The expanded strip keeps its device selector, arm and monitor buttons. The separate record mode and Input FX shortcuts return when the full controls in Track → Input are out of view.

## Loop tempo and timing

Open Event → Timing for Resize with tempo. Position and Length stay visible above the event switches. For one audio event, saved BPM and embedded tempo tags take priority. Otherwise ReaSpect scans up to 30 seconds of the original waveform for repeated attacks. **Audio BPM** shows the detected pulse between 60 and 200 BPM. Detection alone leaves the project untouched. Weak beats, irregular rhythms and half-time patterns can give ambiguous results. If no clear pulse is found, ReaSpect uses a BPM label in the filename or shows **Est. BPM** based on the existing rate or loop length. Enter the original BPM to save it on the take and match the project. Right-click the field to clear the saved value without changing playback.

The BPM beside the buttons is the calculated playback tempo. **0.5x** doubles the duration and **2x** halves it. **Match** fits the loop to the project tempo at its start. These buttons and manual source BPM changes resize from the start to keep the same source span and loop count, leaving Preserve pitch unchanged. Match is a one-time adjustment. For MIDI or multiple takes, the two speed buttons scale each current rate independently. The ordinary Rate dial still keeps the event edges fixed.

Timing → End (resize) accepts an absolute project time in seconds. Typing applies on Enter or focus loss. Dragging previews the new end immediately.

## Workflow controls

Right-click the Event badge or name. Copy one event, select destinations and choose the groups to paste or reset. The clipboard lasts until you close ReaSpect 2. The number beside each command counts eligible events on the inspected track. When eligibility differs, each group shows its Paste / Reset counts. Reset can affect both audio and MIDI even when the copied take matches only one type. Audio and MIDI take settings paste only between matching types. Manual fades can transfer between types and are limited to the destination length. Paste and Reset skip locked destinations. Automatic fade sides are excluded on both source and destination. They preserve item position, length, source, polarity and switches such as Loop and Mute. Audio playback rate includes Preserve pitch. Reset uses unity gain and rate, centered pan, zero pitch, preserve pitch on and zero-length linear fades for the checked groups.

Drag mixed audio or MIDI knobs to adjust the group relatively. Type a number below to set a shared value. Double-click a knob to reset. Enable Require Alt for wheel edits under Settings → Layout to scroll over controls without changing them.

A white line tracks playback over the audio waveform. Dashed lines mark loop repeats when there is room to show them. These guides hide during a zoomed fade drag.
