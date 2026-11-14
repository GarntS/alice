# Layer Shell Windowing Specification

## Purpose
Define native window creation, layer-shell integration, panel placement, and GTK fallback behavior.
## Requirements
### Requirement: Layer-shell capability detection
Alice SHALL detect whether the Wayland compositor advertises `zwlr_layer_shell_v1` through the Rust layer-shell library.

#### Scenario: Application activates
- **WHEN** the GTK application activates
- **THEN** Alice SHALL call the Rust FFI capability probe
- **AND** Alice SHALL use layer-shell configuration when both the Rust probe and `gtk-layer-shell` support are available

### Requirement: Bar window configuration
Alice SHALL configure each main bar window as a top layer-shell surface on its associated monitor when layer-shell is supported.

#### Scenario: Layer-shell bar is created
- **WHEN** a bar is created at startup or for an output becoming active during the session
- **THEN** it SHALL be anchored to that monitor's top, left, and right edges
- **AND** it SHALL use the top-layer namespace and reserve an exclusive zone for its 44 px height

### Requirement: Panel window configuration
Alice SHALL create floating panel windows lazily and position them relative to the bar that captured the panel anchor.

#### Scenario: Panel is shown
- **WHEN** Flutter sends `showPanel` with a panel id, source bar identity, output-local anchor, alignment, size, and gap
- **THEN** the C++ runner SHALL create or reuse a panel `FlView`
- **AND** it SHALL attach the panel to the source bar's monitor
- **AND** it SHALL calculate the panel's horizontal placement from the output-local anchor
- **AND** it SHALL notify Dart of the secondary view id after the native window is shown

#### Scenario: Panel is shown from a monitor with a non-zero desktop origin
- **WHEN** a user opens a panel from a bar whose monitor has a non-zero virtual-desktop X or Y origin
- **THEN** the panel SHALL remain positioned relative to the source bar's monitor
- **AND** its placement SHALL not depend on that monitor's virtual-desktop origin

### Requirement: Single visible native panel
Alice SHALL ensure only one native panel window is visible at a time.

#### Scenario: A second panel is opened
- **WHEN** `showPanel` is called for one panel id
- **THEN** the runner SHALL hide any other visible panel windows
- **AND** the runner SHALL record the requested panel as current

### Requirement: Dismiss overlay
Alice SHALL provide a native click target that dismisses the current panel when the user clicks outside the panel on its source monitor.

#### Scenario: A panel is shown from a bar
- **WHEN** Alice displays a panel invoked from a bar
- **THEN** it SHALL attach the dismiss overlay to the same monitor as that panel

#### Scenario: Dismiss overlay is clicked
- **WHEN** the dismiss overlay receives a button press
- **THEN** Alice SHALL hide the current panel and dismiss overlay
- **AND** Alice SHALL notify Dart that the panel has hidden

### Requirement: Fallback GTK windows
Alice SHALL fall back to non-layer-shell GTK window configuration when layer-shell support is unavailable.

#### Scenario: Layer-shell is unavailable
- **WHEN** layer-shell support is not detected or `gtk-layer-shell` is unavailable
- **THEN** Alice SHALL configure undecorated GTK windows with keep-above behavior where implemented

### Requirement: Output presentation retirement
Alice SHALL retire closed output presentations without terminating the engine session, and SHALL reconcile presentations with the currently active outputs. Duplicate or differently ordered close and removal notifications SHALL NOT create duplicate bars or access retired presentations.

#### Scenario: Compositor closes a bar during output removal
- **WHEN** the compositor closes a bar surface and its output is removed
- **THEN** Alice retires that presentation and remains running
- **AND** its behavior is safe whether the close event or monitor-removal notification arrives first

#### Scenario: Closed surface on an active output
- **WHEN** a bar surface closes while its output remains active
- **THEN** Alice retires the closed presentation and creates a fresh bar for the active output without restarting its engine session

### Requirement: Removed output invalidates transient UI
Alice SHALL dismiss panels, dismiss overlays, and popups associated with a removed output and invalidate their anchors and pending presentation requests.

#### Scenario: Source output disappears while panel is open
- **WHEN** the output hosting the source bar of an open panel disappears
- **THEN** the panel and its dismiss overlay are dismissed and the panel-open state is cleared
- **AND** bars on remaining outputs remain usable

#### Scenario: Output returns after transient dismissal
- **WHEN** an output returns after its transient UI was dismissed on removal
- **THEN** Alice does not automatically reopen that UI or reuse its obsolete anchor

