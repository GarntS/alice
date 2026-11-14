## MODIFIED Requirements

### Requirement: Bar window configuration
Alice SHALL configure each main bar window as a top layer-shell surface on its associated monitor when layer-shell is supported.

#### Scenario: Layer-shell bar is created
- **WHEN** a bar is created at startup or for an output becoming active during the session
- **THEN** it SHALL be anchored to that monitor's top, left, and right edges
- **AND** it SHALL use the top-layer namespace and reserve an exclusive zone for its 44 px height

## ADDED Requirements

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
