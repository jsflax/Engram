# Changelog

All notable changes to Engram are documented in this file.

> Formerly "ClaudeMemory" — renamed in v0.12.0 to be tool-agnostic.

## [0.17.7] - 2026-12-06

### Added

- Sync v2 unified `memory-v2.sqlite` `ScopedLattice` storage and non-destructive
  migrator (introduced across `v0.17.0`–`v0.17.6`), recall/advise topic filters,
  `skipAutoConnect`, importance staleness exemption, and `X-Engram-Run-Id`.
- Musl C stdlib import support in `EngramMemoryCore` for static Linux hooks.

### Fixed

- Enroll the Antigravity session learner, preserve inline tags, and detach the
  Stop hook worker (`#96`).
- Allow `swift-crypto` `3.0.0..<5.0.0` so Linux servers with `stripe-kit` resolve
  cleanly (`#92`).

### Changed

- Pin `lattice` to published `4.0.2` (`a266b10e`) and `LatticeCore` to published
  `4.0.5` (`3ca738f7`) across both root and Xcode `Package.resolved` lockfiles,
  bringing in Sync v1 derived-handle `LocalHistoryMode` trigger preservation,
  never-reused `swift_lattice` identity, `LatticeCache::evict()` re-entrancy
  safety, and RAII `ctor_rollback_guard` constructor-unwind cleanup.

## [0.16.0] - 2026-11-14

### Added

- Expose reusable `EngramLattice` storage, `EngramCoreML` embedding and
  `EngramGraphUI` rendering libraries from the root package, alongside shared
  memory/model contracts and macOS-hosted graph/HUD wire contracts. Existing
  application executables and test targets remain in the root package.
- Add agent-private memory stores with explicitly granted read-only recall
  sources and authenticated snapshot transfer verification. Stores admit at
  most eight shared sources; transfer verification defaults to 100,000 records
  and 256 MiB of content, and proves only the supplied owner and snapshot.

### Changed

- Use the owned CoreML engine behind desktop `EmbeddingService`, removing the
  SwiftLM package dependency. `CoreMLMemoryEmbedder` loads bundled model and
  tokenizer assets locally; the desktop loader can still use Hub when no
  tokenizer directory is supplied.
- Require Lattice at exact 3.1.2, LatticeCore from 3.1.1 and the owned Swift SDK
  at exact 0.13.1. Both root and Xcode lockfiles select Lattice 3.1.2,
  LatticeCore 3.1.1 and SDK 0.13.1. Linux requires Swift Crypto from 4.0.0.

### Fixed

- Clear pending embedding state in the same transaction that commits completed
  vectors, including durable operation edits and embedding migration. Preserve
  memories for text retrieval when embeddings are unavailable.

## [0.15.28] - 2026-10-24

### Fixed

- Let initialized Codex hooks continue while another hook holds the setup lock,
  preventing setup contention from dropping Stop work before it reaches the
  learner queue. First-time setup waits within the existing hook deadline.

### Added

- Add optional GPU force timing diagnostics to distinguish preparation,
  submission delay, GPU execution, readback, and MainActor delivery when
  investigating visualizer delays. Logging is disabled by default and uses
  a bounded background writer.

## [0.15.27] - 2026-10-24

### Fixed

- Explicitly disable both Codex collaboration feature versions for isolated,
  ephemeral session learners, whose temporary sessions have no saved rollout.
- Preserve the selected model and reasoning effort, including Ultra, together
  with the learner's existing tool limits and verified-completion requirements.

## [0.15.26] - 2026-10-24

### Fixed

- Reuse unchanged project and topic mappings during graph edge updates, reducing
  repeated layout preparation while keeping springs and moving group centers current.
- Use measured CPU availability and memory pressure for background learning on
  macOS, allowing work when capacity is available despite a high load average.
- Recheck admission after sampling without holding learner locks; preserve
  existing cooldowns, concurrency limits, retry windows, and pending work.

## [0.15.25] - 2026-10-24

### Fixed

- Automatically retry Codex session learning after a temporary load, cooldown,
  or concurrency refusal, with one coalesced waiter per learner state directory
  and a maximum 15-minute retry window.
- Recheck current policy, runtime, and session identity before retrying, and
  release worker, enqueue, provider, and shared admission locks while waiting.
  Existing provider budgets and paused-work protections remain in effect.
- Keep refused work pending if admission remains unavailable or the waiting
  process exits; a later lifecycle event can retry it.

## [0.15.24] - 2026-10-24

### Fixed

- Reuse existing graph edges when any source adds new edges during loading,
  avoiding repeated whole-graph duplicate and visibility scans. Preserve source
  order, duplicate precedence, hidden edges, and late-arriving endpoints.

## [0.15.23] - 2026-10-24

### Fixed

- Complete access-only memory updates without rebuilding derived graph data or
  restarting a settled graph layout. Full scans and structural updates still
  publish their complete results.
- Preserve the latest memory access times when live updates finish, including
  batches that also contain structural graph changes.
- Avoid whole-graph lookup rebuilding in the render loop and resolve the
  reticle node directly, while preserving duplicate precedence.

## [0.15.22] - 2026-10-24

### Fixed

- Reuse unchanged edge endpoint/project lookups and GPU tree uploads as large
  graphs update. Current positions, duplicate precedence, colors and physics
  cadence remain unchanged.
- Prevent cleanup failures from hiding the original advice error or leaving
  success bookkeeping; expose both failure causes in hook status.

### Added

- Add the `runtime_info` MCP tool to identify the process serving the current
  connection, making it easier to check which running Engram instance a
  session is using.

## [0.15.21] - 2026-10-24

### Fixed

- Apply sidebar tab selections immediately in app state and save the preference
  in the background. Selecting a tab no longer waits for a database write.
  Windows share the selection, newer choices stay current while older saves
  finish, and failed saves offer Retry.
- Avoid repeatedly comparing unchanged graph edges during eligible loading
  batches: new edges appended by the lowest-priority galaxy in merge order,
  with existing nodes and filters preserved. Duplicate precedence, hidden
  relations, and late endpoints remain correct; edits, removals, visibility
  changes, and galaxy changes retain conservative rebuilding.
- Preserve paragraphs and lists in Slack release announcements, including
  wrapped prose. Skip confirmed deliveries on repeated workflow runs and hold
  ambiguous delivery failures for inspection before retrying.

### Notes

- The latest tab preference may remain unsaved if Engram exits while its
  background save is pending.

## [0.15.20] - 2026-10-23

### Fixed
- Suspend fully transparent near and far nebula emitters so hidden effects do
  not continue particle simulation. Restore opacity before reactivating an
  emitter, including small positive fades, and preserve visible particle density.

### Changed
- Update Lattice Swift SDK to 2.2.5 while retaining LatticeCore 2.2.8.

## [0.15.19] - 2026-10-23

### Fixed
- Avoid remapping retained graph rows and indices when a validated publication
  only appends nodes at the tail or adds no visible nodes. Interior insertions,
  duplicate precedence, hub updates and conservative rebuild behavior remain
  unchanged.
- Attribute Codex advice and lifecycle receipts to the concrete agent when
  sessions share a root envelope. Preserve separate shared-session records and
  explicitly mark legacy receipts whose agent identity is unknown.

## [0.15.18] - 2026-10-23

### Fixed
- Reuse unchanged graph metadata when earlier galaxies add batches during
  loading. Retained nodes avoid repeated UUID, project and topic indexing,
  while graph order, duplicate precedence, positions and centroid update
  cadence remain intact. Edits and provider changes keep the full rebuild path.
- Native build supervision tolerates transient process-inventory timeouts
  and requires a recovered observation before reporting success.

## [0.15.17] - 2026-10-23

### Fixed
- Visualizer audio and point lights fetch individual simulation positions
  directly, avoiding graph-wide position dictionary construction for sparse
  lookups and empty near-node scans. Node selection, sound limits, update
  cadence, glow behavior and missing-position handling are preserved.

## [0.15.16] - 2026-10-23

### Fixed
- Updates LatticeCore to 2.2.8 so malformed audit frames are rejected before
  applying or acknowledging entries, and invalid entries that reuse an
  earlier ID cannot advance the sync cursor.
- Learner health now explains shared worker launch delays in hook status and
  the app, including recorded load, cooldown eligibility, age and task scope.
  Historical or unrelated checks do not replace the current task's status.
  Launch limits and lifecycle-triggered retry behavior are unchanged.
- Visualizer flow particles request graph positions only when a new particle
  batch is due, avoiding unused full-map reads between spawns. Particle detail,
  spawn timing, endpoints and aging are preserved.

## [0.15.15] - 2026-10-23

### Fixed
- Background Claude launches reset inherited signal masks in their dedicated
  child before starting the shell. This prevents Linux shell waits from hanging
  after provider exit while preserving the calling app's signal state and the
  provider admission lease.
- Visualizer drawer presentation now updates a child view instead of the graph
  root. Opening reuses the panel summaries maintained by graph publications
  instead of requesting another full rebuild. Hover, pin and hide behavior are
  preserved; visible input latency still requires on-device measurement.
- Interactive `remember`, `update`, new-edge `connect`, `merge`, `organize`
  and `consolidate` use checked transactions and at most three BEGIN attempts,
  with 100/300 ms backoff plus jitter. Retries stop once the body has entered;
  body or COMMIT failures are never replayed. The 6.5 s budget governs retry
  admission, not the whole write call. The schema-1 five-key busy receipt is
  preserved; the operation ledger retains its separate tighter retry policy.
- Hook advice and lifecycle recalls skip access-stat writes. MCP recall bumps
  at most 128 unique hub rows through an independent handle with a 75 ms lock
  wait, and drops the optional update on contention. Recall results remain
  complete; mirror-only rows remain visible without statistics writes there.
  Access counts and last-access times are approximate ranking/timeline hints.
- The sample gate distinguishes failed vector queries from a verified empty
  search scope. New stores can start learning, expired/deleted rows do not
  prevent bootstrap, and an actual distance of exactly 1.0 remains valid.
  Queries with no usable distance in a populated scope skip the learner.
- Structured recall results include rendered text and row topic/content with
  the existing foreign-content fencing. Connected-row content uses the same
  bounded preview as rendered recall; identity/privacy fields are preserved.
- Compaction failures remain visible after a subsequent checkpoint clears
  Lattice's thread-local error slot. Startup and hourly maintenance log the
  captured failure instead of treating it as a successful zero-row prune.

### Changed
- Claude background subprocesses and Codex learner workers share a kernel
  lifetime lock and a durable 10-minute start cooldown. Missing load readings,
  corrupt state and failed cooldown persistence refuse admission explicitly.
  A live lease never expires based on PID age. Waiting wrappers retain the
  lease while their provider child runs; native Codex executor/probe children
  inherit it separately from the exclusive writer fence. The shared cooldown
  throttles starts but does not guarantee fairness between providers.
- Native and Python provider guards retain admission until they reap their own
  provider child. Cancellation and deadlines send TERM, then KILL after a
  three-second grace period. Providers that close inherited descriptors or
  ignore TERM cannot cause an early lease release. External destruction of
  the guard and descendants that leave the owned group remain outside this
  direct-child termination guarantee.
- Maintenance requires 300 local Memory writes and a 60-minute cooldown.
  Its completion baseline excludes all writes observed through that head,
  including concurrent writers; AuditLog cannot attribute them to maintenance.
  Failed head queries preserve the previous baseline. Launching never replaces
  a completion baseline with an older head if the child finishes immediately.
- Advice can omit secondary databases when opening the hub and loading the
  embedder consume over 40% of its recall budget. The reduced search scope is
  logged. Maintenance checks also require remaining budget and readable load
  below the configured ceiling. Recall-budget overrides leave headroom below
  both the registered host timeout and the whole-hook watchdog.
- The daemon hub requests a 2 s BEGIN acquisition wait instead of Lattice's
  30 s default. This does not impose writer priority, a lock-holding limit or
  a whole-delivery deadline. Qualification includes a dedicated real IPC
  contention/recovery test; cold setup and dependency-owned behavior are
  tracked separately.

## [0.15.14] - 2026-10-21

### Fixed
- Reuse merged cross-galaxy edges during verified node appends when edge
  visibility cannot change. Track missing endpoints so newly arriving nodes
  still reveal the appropriate edges.
- Preserve first-wins edge precedence and ordering, and rebuild after edge,
  filter, node edit, removal, or galaxy changes. Add six integration regressions
  covering incremental reuse and fallback behavior.

This avoids repeated full edge merges during eligible appends. Live measurements
are still required to establish startup or frame-rate improvement.

## [0.15.13] - 2026-10-19

### Fixed
- Prepare the mascot asset once after a successful load and share pending work
  between concurrent requests. Give each project an independent recursive clone;
  failed loads remain retryable.
- Reuse fixed geometry for the arcane circle, conjure orb and holo screen while
  preserving independent project effect entities and material values.
- Forward the Show mascots setting to the scene. Hiding mascots disables their
  complete subtree and frame updates; showing them resumes retained entities
  and state.

These changes remove repeated preparation. Live measurements are still required
to establish startup, frame-rate or memory improvement.

## [0.15.12] - 2026-10-19

### Diagnostics
- Extend the optional visualizer frame log with monotonic callback spacing,
  previous-callback logging time, and main-thread load and force application
  timings. Distinguish unavailable intervals and queue samples from measured
  zero values. Existing frame budgets and animation cadence are unchanged.
- Preserve the disabled path without additional clock reads. These measurements
  help investigate remaining visualizer delays; this release does not claim a
  performance improvement.

## [0.15.11] - 2026-10-19

### Fixed
- Keep visualizer node snapshots when a repeated hub insertion leaves membership
  unchanged. Refresh affected hub flags without rebuilding unrelated nodes,
  preserving node edits, deletion and galaxy precedence.
- Include SubagentStop events in the Codex hook-status report.

### Diagnostics
- Correlate detached Claude learner starts and exits with their originating
  session, trigger, run and process in the existing session log. Exit status
  describes the process outcome; memory persistence still requires readback.

## [0.15.10] - 2026-10-19

### Fixed
- Reuse visualizer project, galaxy and cluster membership during centroid and
  radius calculations, preserving live positions and the existing refresh cadence.
- Align Claude session learner prompts and installer guidance with the privacy
  contract: ordinary work follows configured sharing; explicit private memories
  stay device-local. Automatic updates use authoritative target metadata and
  preserve the target's privacy and project.
- Correct conflicting storage and privacy comments across bundled prompts and
  native tool descriptions.

### Diagnostics
- Add optional callback, force preparation and provider-stage timings to the
  existing frame log. Preserve the existing frame and update performance budgets.

## [0.15.9] - 2026-10-19

### Fixed
- Reuse visualizer node, hub and edge metadata between changes while keeping
  camera, live positions and animation current. Extend verified appended nodes
  and reuse project/topic membership during label calculations.
- Include stored privacy and project metadata in recall results so the session
  learner can check update targets without inferring privacy from memory text.
- Remove the learner's private-duplicate fallback for unknown target privacy.
  Clarify that paths, device names and deployment facts alone do not request
  device-local storage; preserve explicit privacy and existing sealed plans.

## [0.15.8] - 2026-10-19

### Fixed
- Let the read-only Codex learner plan from a complete oversized message up to
  262,144 characters within the existing scan budget. Preserve the original
  cursor on refusal and keep saved plans and shared settings unchanged.
- Show transcript blocking reasons in hook status so a stopped learner reports
  the cause instead of appearing to have healthy queued work.
- Reuse unchanged visualizer node snapshots when edges, colors or loading status
  change. Track hub changes separately so hub styling remains current.
- Extend streamed node routing and snapshots from store-verified prefixes,
  preserving preview edits, deletion, filtering and galaxy precedence.
- Update project and topic label membership from appended nodes while retaining
  full refreshes after edits and position-dependent cluster calculations.

## [0.15.7] - 2026-10-18

### Fixed
- Avoid duplicate centroid calculations and group-buffer uploads when GPU force
  topology changes. Compute centroids from the latest positions on the first force
  pass while preserving the existing refresh cadence.

### Validation
- Require three Metal regressions covering first-pass positions and refresh
  cadence, group reassignment and buffer growth, and asynchronous preparation.

## [0.15.6] - 2026-10-18

### Fixed
- Let the Codex learner process a complete message that exceeds its normal batch
  target using the existing 48,000-character ceiling, without truncating or skipping
  messages. Existing settings and previously sealed plans retain their limits.
- Throttle centroid and cluster calculations during streamed graph loading while
  preserving the first preview, immediate node updates, and the final refresh.
- Clarify that existing Codex MCP connections have a separate refresh lifecycle
  from plugin hooks and learner workers.
- Correct project-policy comments to distinguish personal device sync from
  explicit group sharing. Private memories remain device-local.

## [0.15.5] - 2026-10-18

### Fixed
- Let new Codex learner plans classify ordinary project knowledge for configured
  sync and sharing instead of forcing every new memory to be device-local.
  Explicitly private memories stay local; existing sealed plans retain their
  original privacy policy and operation payloads.
- Correct model comments and tool descriptions that claimed private memories
  sync to personal cloud backup. Private means device-local.
- Route hooks and new learner batches to the installed, enabled Engram plugin
  through the supported plugin registry, with a bounded lookup and one handoff.
- Compare reviewed memory dates by their exact numeric value, so equivalent JSON
  integer and SQLite real values do not create a false readback hold.
- Create the standalone learner’s runs directory with private permissions even
  when the shell uses a permissive default file mask.
- Validate large excluded transcript records against the reviewed source interval
  instead of the smaller report-file limit, retaining configured scan and JSON checks.
- Recognize completed reviewed accounting with zero or more writes in hook
  status, preserving strict receipt validation and historical outcomes.
- Read project and topic counts with grouped database queries instead of loading
  complete memories and issuing a separate count for every group.
- Adopt Lattice 2.2.1 and LatticeCore 2.2.1, including grouped-count support and
  a fix for concurrent reads repopulating cached rows while a store closes.
- Reuse indexed glow color lookups and refresh selected particle links after
  graph deletion, reordering or provider replacement.

## [0.15.4] - 2026-10-18

### Fixed
- Give normal learner writes their own thirty-second execution budget and
  retain precise failure codes, phases and cleanup diagnostics.
- Continue unfinished plans after a plugin upgrade using authenticated retained
  inputs and current policy, preserving the original operation IDs and receipts.
- Retain a plan's original implicit temporary directory when resuming it, so a
  different worker launch environment does not falsely change its memory backend.
  Explicit environment settings and other backend identity checks remain exact.
- Accept the same complete, unique preserved-memory inventory in a different
  order without changing the original held records or replaying saved writes.
- Reuse simulation node indices while the visualizer loads appended nodes instead
  of rebuilding the full lookup each time. Refresh indices after deletion,
  reordering or simulation replacement, and resolve nodes that arrive later.

## [0.15.3] - 2026-10-18

### Fixed
- Prevent failed learner recoveries from monopolizing the shared worker. Persist
  fair scheduling across worker restarts and back off unchanged failures so
  other sessions and later recovery candidates can make progress.
- Accept the normal reconciliation pause during fully reviewed historical
  recovery, including expired updates, while retaining exact request, source,
  admission, saved-write and publication checks.
- Accept explicitly reviewed installation evidence when an upgrade restored the
  same known durable gateway bytes, so proven zero-write startup failures can
  retry without changing their original settlement, cursor or backoff.
- Account fully reviewed historical learner attempts through the existing complete-plan
  executor and publication flow. Preserve acknowledged writes, reject unknown outcomes
  and expired intent replay, and keep the original hold until all reviewed residuals settle.
- Accept completed progress messages between a historical tool call and its result
  while continuing to require the exact matching call, acknowledgment and audit.

## [0.15.2] - 2026-10-18

### Fixed
- Release zero-write learner startup holds when the pinned durable gateway proves
  no mutation was forwarded; preserve the old receipt, cursor, queue and backoff.
- Treat recoverable provider reconnect notices as notices when the same turn
  completes successfully. Keep malformed, terminal and write failures visible.
- Retry failed learner runs with authenticated proof that every operation is
  absent, preserving their cursor and backoff instead of creating a false hold.
- Make the Codex plugin learner collect and validate a complete read-only plan
  before writing memory. Save stable operation IDs and resume interrupted writes
  from that plan without rerunning the provider or duplicating completed writes.
- Keep slow learner startup and native execution outside lifecycle enqueue locks.
- Start the native status-request timeout after transcript preflight and reuse
  validation of identical source/history bytes. Continue checking current bytes,
  permissions, saved memories and execution ownership before each request.
- Preserve native auto-connect edge IDs when accepting a committed remember
  receipt, so a successful write does not leave the learner falsely held.
- Bind a stable default native PATH for new learner plans so temporary host
  PATH prefixes cannot prevent a later process from resuming the saved plan.
  Explicit user environments and existing sealed routes remain exact.
- Prevent losing learner lock contenders from changing the active owner's lock
  metadata. Tolerate older runners reapplying the same lock permissions while retaining
  file replacement, ownership and permission checks; report actual contention.
- Release background embedding-migration read snapshots before model waits and
  on every exit, preventing idle database read locks from outliving a request.
- Load the visualizer in bounded batches, show recent memories early, and attach
  observers before the baseline read so changes during loading are not lost.
  Optional clustering no longer delays graph completion.
- Prevent an older running app from replacing newer installed command-line tools.
- Bound hook-status output while preserving held and incomplete learner states.
- Retain private, typed gateway startup diagnostics and show their stage and cause
  in failed-run and hook-status reports without exposing prompts or environment.

### Compatibility
- Existing held runs still require evidence-based reconciliation; upgrading does
  not discard successful writes, move transcript cursors, or reset memory lifetimes.
- The complete-plan learner applies to the Codex plugin. Claude Code keeps its
  existing native hook and session-learner integration.

## [0.15.1] - 2026-10-17

### Fixed
- Give the memory service independent database connections before it accepts
  requests, so background workers cannot share its SQLite transactions. Failed
  startup releases partial connections, and storage does not retain the service.
- Return storage-open failures through typed and MCP calls without terminating
  the process. Durable operations reject missing group stores even when those
  stores disappear before the service first opens its connections.
- Bound the final embedding-migration checkpoint so retained read snapshots do
  not block foreground vector-index creation for the full database busy timeout.
- Resume reviewed V1-to-V2 learner migrations of up to 192 sessions in bounded,
  verified steps. Preserve holds and exact plans across migration and release,
  with explicit progress receipts and unchanged admission checks.
- Support explicitly reviewed recovery of an expired replacement update followed
  by a verified pre-transaction no-write remember. Preserve the original row and
  lifetime, require complete transcript coverage, and perform no memory writes.
- Load an established operation-ledger identity without unnecessarily requesting
  the SQLite writer lock. Genuine read errors still fail closed, and first-time
  creation retains its checked transaction and bounded admission policy.
- Adopt Lattice 2.1.0 and Core 2.1.0 so startup skips unnecessary sync-repair
  transactions. Required repairs recheck acknowledgements from current live
  channels under writer ownership and preserve caller-owned transactions.
- Finalize SQL statements before releasing connection ownership. Preserve every
  committed notification across later query failures and rollbacks, and deliver
  observer callbacks after releasing the SQLite connection lock.
- Release the memory service's own completed read snapshots before typed vacuum
  maintenance. Independent readers still constrain checkpointing and prevent
  a false claim that the WAL was truncated.

### Compatibility
- Existing learner holds, operation receipts, memory IDs, enrollment frontiers,
  cursors, and original memory lifetimes remain intact across upgrade.

## [0.15.0] - 2026-10-16

### Added
- Durable native memory operations commit mutations and operation receipts
  together. Stable operation IDs resolve lost acknowledgements without repeating
  an append or replaying a provider run; changed payloads under the same ID are
  rejected.
- Explicit reviewed recovery commands for supported legacy holds. Recovery
  preserves successful memory IDs, original failures and lifetimes, and advances
  only reviewed history. Uncertain writes and changed evidence remain held.

### Fixed
- Preserve a learner reconciliation hold when an earlier batch reached its run
  limit; allow explicit resume of an eligible unchanged pending request.
- Seal Codex learner inputs before dispatch, retain native writer ownership until
  handlers drain, and recover interrupted cursor and queue publication while
  preserving newer pending work.
- Bind V2 transcript identity to its APFS volume and inode, with explicit bounded
  migration that preserves the original enrollment frontier and held history.
- Show held learning, partial writes, interrupted publication and retrospective
  recovery separately in hook-status and the app. An old success timestamp or
  enabled hook is no longer presented as evidence of current successful learning.

## [0.14.10] - 2026-09-24

### Fixed
- Report memory updates as successful only after a checked transaction commits on the database connection that owns the selected memory, including synced and group memories.
- Recognize update attempts that stop before a busy database transaction begins as verified no-write failures; preserve reconciliation for uncertain writes.
- Check edge restoration during undelete and propagate failures without claiming that an already committed memory update wrote nothing.
- Show Codex session learners only the write options their restricted gateway accepts, including exact memory IDs and preserved privacy for updates.
- Instruct Codex session learners to stop making tool calls after an MCP error, avoiding follow-up writes after a rejected call; conservative completion and reconciliation checks remain unchanged.

## [0.14.9] - 2026-09-23

### Fixed
- Prevent background and active-use app crashes caused by repeated reads of Galaxy callbacks growing the invocation stack.
- Repair missing Claude Code memory MCP registration on app launch, including GUI launches without Claude on PATH; verify registration and retry failed setup without requiring an app upgrade.
- Keep existing customized MCP servers and other user configuration intact during registration repair.
- Keep memory and graph updates inside one checked transaction and publish bookkeeping only after commit.
- Let Codex learning recover on a later turn when a busy database prevents the write transaction from starting; preserve reconciliation for uncertain writes.
- Recognize verified near-duplicate responses without blocking future learning, and classify startup failures separately from uncertain writes.
- Preserve Codex task identity across APFS device renumbering and provide bounded migration with checks for other active tasks.
- Include published Lattice Core 2.0.7 fixes for concurrent row-ID generation, text bytes, attachment aliases, numeric defaults, and snapshot initialization.
- Send and verify the normal Slack release announcement for release-tool dispatches as well as tag pushes.

## [0.14.8] - 2026-09-19

### Fixed
- Compile graph exclusion checks under Swift 6.4 without moving actor-isolated
  models into a Boolean autoclosure.
- Isolate MCP protocol output from native library diagnostics and accept the
  structured experimental capabilities sent by Codex clients.
- Bound MCP database-open lock waits and exit when the client closes its input,
  even when blocking database calls occupy the cooperative thread pool.
- Use checked transactions for best-effort recall statistics so a storage
  failure is reported instead of continuing after a failed transaction start.
- Include the actual advice query as JSON-quoted provenance, preventing a
  multiline query from introducing extra result headings.
- Keep advice within its overall character budget, including query provenance,
  headings, and truncation markers, and report only memory IDs retained in it.
- Report database lock failures and other storage error categories through MCP
  without exposing internal SQL, file paths, or memory contents.
- Persist project changes made through the typed Swift memory service, including
  project-only updates and updates that also edit a topic.
- Preserve plugin-owned Codex configuration during native app/CLI installation;
  the updated standalone learner declines automatic hooks when Engram is
  configured as a plugin. Existing standalone installations have an explicit,
  ownership-aware migration that preserves their state.

- Report busy, partial, and failed maintenance outcomes instead of claiming that
  vacuum or WAL checkpointing always succeeded.
- Select the CLI download by its exact archive name when the release also
  contains a Codex plugin archive.
- Apply the owned MCP SDK mirror to Xcode as well as SwiftPM, and require the
  committed dependency versions throughout release builds.

### Added
- Package **Engram for Codex** alongside the native app and CLI: signed native
  memory MCP, seven skills, the app icon, and nine lifecycle/tool hook events.
- Automatically enroll tasks at their observed transcript boundary, serialize
  bounded session learners per host, preserve child boundaries and cursors, and
  hold uncertain writes for reconciliation instead of replaying them.
- Resolve plugin policies by the installed marketplace identity, including team
  marketplaces, while respecting explicit disables and custom memory servers.
- Publish a deterministic plugin archive and file manifest tied to the native
  release receipt. Deployment state, private paths, and credentials are excluded.

### Dependencies
- Adopt published Lattice 2.0.0 and LatticeCore 2.0.5, including checked
  transactions, reader-lifetime fixes, observer/relay corrections, and scheduler-aware
  transport ownership. Rebuild Core, models, native bridges, and transport factories
  together for the C++ factory interface change; audit retention remains disabled
  by default.
- Preserve the owned MCP SDK 0.13.0 capability-decoding fix. No unreleased
  batch/projection APIs or performance speedup claims are included.

## [0.14.7] - 2026-09-09

### Added
- **Automatic Codex session learning.** Native Stop, PreCompact, and SessionEnd
  hooks enqueue visible conversation excerpts for a serialized learner using the
  signed-in Codex account. Fork boundaries, incremental cursors, recursion guards,
  and independently verified MCP receipts prevent inherited-history replay and
  false reports of successful memory capture. New memories are private and carry
  source-session provenance; each batch has fixed time and tool budgets.
- **Codex setup ships with every installer.** Source installs, signed CLI
  downloads, and GUI upgrades share the same ownership-aware installer. Python
  3.11+ and a native-hook-capable Codex CLI are required. Users review exact hook
  definitions through Codex `/hooks`; other hooks, notifications, and custom MCP
  settings are preserved. Status and retry commands expose pending or failed work.

### Fixed
- Subagent compaction hooks are bound to the child transcript even when Codex
  supplies the parent session ID. Explicit subagent metadata and a known history
  boundary are required; siblings retain separate cursors and inherited history
  remains excluded. Ordinary forked roots cannot use this identity exception.
- A later hook with no new visible content preserves the prior successful run's
  receipt and timestamp in learner status.
- Learners distinguish primary write receipts from automatically linked memory
  IDs when reporting completion, preserving strict independent receipt checks.
- Download installation preserves Developer ID signatures instead of replacing
  them with ad-hoc signatures, retaining the release's keychain identity.

## [0.14.6] - 2026-09-09

Unpublished validation candidate, superseded by 0.14.7 after a live check exposed
ambiguous instructions for reporting automatically linked memory IDs.

## [0.14.5] - 2026-09-09

Unpublished validation candidate, superseded by 0.14.6 after checking native
subagent hook identity handling.

## [0.14.4] - 2026-09-09

### Performance
- **The menu-bar activity feed reads only its latest 20 memories.** Reads
  happen off the main thread, bursts of database changes are coalesced,
  and relative timestamps no longer re-enumerate the database every second.
  Cached rows survive closing the feed, and its subscription restarts on
  every opening of macOS's reused status panel.
- **Sidebar statistics, recent activity, and log tails are cached.** Log
  reads are bounded and run in the background; opening panels no longer
  sorts or scans the full graph on the main thread.
  Project and relation rows are laid out lazily, with configuration read
  once per render instead of repeatedly for each row.
- **Graph loading yields between small batches.** Semantic embedding work,
  label-atlas rasterization, and mascot information cards run in the
  background, with obsolete work discarded when the graph changes.
- **Settled graphs avoid redundant rendering work.** Position revisions,
  complete visibility-cache invalidation, and stable GPU instance slots
  reduce repeated data preparation and uploads without lowering visual
  budgets. Settled nebula emitters also avoid redundant transform writes.
  Bounded upload buffers are reused only after the GPU finishes
  reading them; failed uploads remain eligible for retry.
- Added isolated macOS profiling fixtures and regression coverage for
  menu SQL work, graph updates, label generation, and GPU instance reuse.

### Known performance limits
- Large real-world graphs still exceed the 33 ms frame target, and some
  automated menu interactions exceed 100 ms. This is an incremental performance
  release, not clearance of every performance gate. See the
  [validation report](https://github.com/jsflax/Engram/blob/v0.14.4/docs/performance/2026-09-09-follow-up.md) for measurements
  and remaining validation gaps.

Hook-side half of the agents-platform "learner nudge" incident fix
(Aug 13: mid-run nudges became the workup agent's posted Linear
"diagnosis"; see the engram-server/overlord waves for the other half).

### Fixed
- **A learner can no longer be nudged to spawn a learner.** The advise
  and pre-tool hooks guarded only against the maintenance subprocess
  (`CLAUDE_MEMORY_MAINTENANCE`) and the failure hook guarded against
  nothing; all three now also stand down inside a spawned learner
  (`CLAUDE_MEMORY_LEARNER`), matching the stop/pre-compact hooks.
- **The stop hook's sample-gate spawn now resolves the hooks binary from
  the running executable** instead of the hardcoded Mac install path
  (`~/.claude/bin/memory-hooks`). In sandboxes the binary lives at
  `/usr/local/bin/memory-hooks`, so every sandbox Stop event exec-127'd
  silently — the learner pipeline never ran in a sandbox even once.

### Added
- **Orchestrated-learner mode** (`ENGRAM_LEARNER_ORCHESTRATED=1`): when
  an orchestrator owns learner triggering (agent sandboxes, where it
  invokes `memory-hooks sample-gate` itself after the run's artifact is
  posted), all in-session learning nudges are suppressed — a mid-run
  nudge lands in the billed, customer-facing transcript — and the
  stop/pre-compact spawn paths stand down so the learner can't
  double-fire. Local (Mac) behavior is unchanged.
- **Spawned subprocesses are bounded.** The detached learner runs with
  `--max-turns 15` and a 12-minute wall-clock kill (portable sh watcher;
  macOS has no `timeout(1)`); maintenance gets wider bounds (40 turns /
  30 minutes). Previously both were unbounded on the host's API key.

## [0.14.3] - 2026-08-13

0.14.2 fixed sync's correctness diseases; this release fixes its
*availability* diseases. If your prompt hook was killed at 60 seconds
with nothing to show for it, if the sync database's write-ahead log grew
to gigabytes while the daemon ran, or if machine-to-machine sync sat
"pending" forever while the log filled with UNIQUE-constraint errors,
this is the fix.

### Fixed
- **The prompt hook can no longer hang to the harness's kill.** Three
  layers, so no single failure wedges it again: hook database opens now
  use a 2-second lock patience instead of the library's 30 (and the
  library now honors that setting for transaction starts, which it
  previously ignored — two hidden 30-second waits were the whole 60
  seconds); everything after recall runs against one absolute deadline
  and falls back to file-backed state on overrun; and an unconditional
  watchdog thread ships whatever was gathered and exits cleanly at
  budget+2s even if a database call is stuck in native code and cannot
  be interrupted. Worst case is now a slightly degraded answer two
  seconds late, never a silent 60-second death.
- **Idle helper processes no longer pin the write-ahead log.** Each MCP
  server that had answered even one call kept a read snapshot open
  indefinitely, and one held snapshot is enough to stop checkpoints from
  reclaiming ANY log space — the log hit 16GB twice this way. Two fixes:
  the internal maintenance timer no longer disarms itself in a narrow
  race while a snapshot is being created (the bug that made snapshots
  immortal), and every tool call now releases all read snapshots when it
  finishes — an idle helper holds zero.
- **Machine-to-machine sync no longer livelocks under load.** Applying
  received changes fought a vector-index maintenance path that blindly
  rewrote index rows it didn't need to touch — tens of thousands of
  constraint failures hammering the write lock. Index reconciliation now
  checks before writing (the common case is now a lock-free read), and a
  batch that fails mid-apply keeps credit for the chunks that committed
  instead of being re-sent in full forever. The stuck machine's four
  frozen windows drain on first reconnect.
- **The daemon now says so when the log is pinned.** If the write-ahead
  log passes 1GB while checkpointing is stuck, the daemon logs which
  processes are holding it — the last two occurrences of this took days
  to diagnose from the outside; the next one is a log line.
- **Sync log lines now say which side wrote them.** The hub and the
  mirror sides of the same channel logged under one identical label from
  one process, which misdirected diagnosis in two incidents running.

## [0.14.2] - 2026-08-11

Finishes the job 0.14.1 started. 0.14.1 stopped sync history from being
*created* without bound, but two defects kept it from being *cleaned up*,
and a third made the app itself crash while syncing. If your database
grew again after 0.14.1, if the app quit unexpectedly while the sidebar
or graph was open, or if sync seemed stuck at "uploading" forever, this
is the fix.

### Fixed
- **Sync could get permanently stuck partway through an upload.** When an
  acknowledgement arrived later than the uploader's patience allowed, the
  upload was resent — correctly — but the entry stayed marked as
  outstanding forever afterward. That frozen marker is the same one that
  gates history cleanup, so a single late acknowledgement could stop a
  machine from ever cleaning up its history again. On the affected
  machine two channels were frozen with 245,550 entries above them that
  the database had already recorded as delivered. Late acknowledgements
  now resolve properly, and every upload pass reconciles its outstanding
  list against what the database actually says.
- **Receiving an update that changes nothing no longer records history.**
  Two synced machines could hand each other the same unchanged rows
  indefinitely, and each machine recorded a full history entry per
  arrival. One machine took on 2.3 million such entries in four hours.
  Updates that would not change a single value are now recognized and
  acknowledged without being recorded — with a durable receipt so
  re-delivery still can't apply stale data over a newer local edit.
- **The app could crash while sync was running.** Every batch of changes
  spawned its own delivery task on a thread with a small stack, and a
  busy sync (hundreds of thousands of rows) spawned thousands of them at
  once; deep enough into the work, the app ran out of stack and quit.
  Delivery now runs on one dedicated thread with room to work.
- **Reading a memory's fields no longer costs one database query per
  field.** Loading a row's values now fetches the whole row once. This
  was the innermost layer of the crash above, and it makes the graph,
  the sidebar, and recall meaningfully faster.
- **Uploads are acknowledged far faster.** The server was writing tens of
  thousands of diagnostic log lines per batch — inside the database
  transaction, on the connection thread everyone else shared — which
  dominated the time to acknowledge an upload and stalled unrelated
  connections. Applying an upload now happens off that shared thread,
  with the per-row logging where it belongs, and acknowledgements are no
  longer sent for acknowledgements (a pointless round trip that ran
  forever).
- **Catch-up can no longer come back empty.** A client whose last-known
  position had been cleaned up on the server received *nothing* on
  reconnect, silently and permanently. It now receives full history.
- **The sync daemon no longer hangs silently when it can't read your
  credentials.** A signature mismatch made the keychain read wait for a
  prompt that can never appear in the background, leaving a daemon that
  looked alive and did nothing. It now gives up, explains the likely
  cause, and restarts.
- **Installing or upgrading no longer resets your hook timeouts.** Any
  value you raised was overwritten on every app launch; a too-short
  timeout means the prompt hook is killed mid-recall and your memories
  quietly don't arrive. Both installers (the app and `install.sh`) now
  merge per hook — your raised timeouts and any hooks of your own under
  the same events survive — instead of replacing whole sections.
- **Related memories could go missing from a project's clusters.** The
  similarity search asked for the closest matches *globally* and only
  then narrowed to the project, so a busy neighbouring project could use
  up every slot and a project's own related memories would never be
  found — losing an entire cluster from the graph. The search is now
  scoped before it ranks.
- **Clustering a project got dramatically cheaper**: 20,802 database
  queries down to 601 for a 200-memory project (~1.2s → ~0.16s), because
  neighbour comparison no longer round-trips to the database per memory.
  This is the work that made opening a large graph slow.
- **The prompt hook no longer writes a debug log on every prompt.** It
  was on unconditionally — 93MB single log files, 748MB accumulated —
  and the writing happened inside the window your prompt waits on. Set
  `ENGRAM_LATTICE_LOG_LEVEL` if you want it back.
- **The prompt hook's maintenance check no longer scans the whole
  history.** It counted matching rows by timestamp over the entire audit
  log — 3.8 seconds on a large database, *after* the recall budget was
  already spent. It now compares against a saved position: 0.05s.

## [0.14.1] - 2026-08-09

Fixes a sync-history defect that could make the memory database grow
without bound — and repairs affected databases automatically. If your
machine felt slow after 0.14.0 (a stalled first launch, laggy project
list, hanging sync toggles, or hook timeouts), this is the fix.

### Fixed
- **Sync history could grow without bound.** Four defects compounded:
  every schema migration re-recorded the entire database into the sync
  history; a shared-graph channel that matched nothing could never
  advance its cursor, which in turn vetoed *all* history cleanup; the
  cleanup itself keyed off a value that skips ahead of un-uploaded work,
  so it deleted nothing rather than risk deleting too much; and the
  uploader re-sent each batch before its acknowledgements could arrive
  (16-26× amplification). On the worst affected machine: 4.7M history
  rows for 28K memories, an 11GB write-ahead log, and a sync daemon that
  never finished uploading. Fixed at the source, with the compounding
  cleanup veto removed.
- **Automatic repair.** Affected databases are compacted at the next
  daemon start (no action needed), and history is now compacted hourly
  rather than only at startup. `memory-sync repair-audit` is the opt-in
  tool that additionally reclaims disk — it backs up every database
  first, refuses to run unless the daemon is stopped and no other
  process holds the files, and reports exactly what it changed. On the
  affected machine: 5.3GB → 844MB with byte-identical recall results.
- **First launch after the 0.14.0 upgrade stalled the app** — the
  one-time re-embedding sweep never flushed its write-ahead log, so
  every reader (the visualizer's graph load, recall) crawled for the
  duration and local-only projects appeared missing. The sweep now
  checkpoints as it goes.
- **Memory recall in hooks is time-budgeted.** A degraded database could
  make the prompt hook run until the harness killed it — silently, with
  no context and no explanation. Recall now gets a budget derived from
  the hook's own configured timeout; on overrun it says so in one line
  instead of stalling your prompt or vanishing.
- **Sync progress logs identify their channel** — several sync channels
  share one log stream, and unlabeled interleaved counters made this
  incident far harder to diagnose than it should have been.

## [0.14.0] - 2026-08-08

Groups: shared memory for teams. Your personal graph stays yours; each
group you join adds a shared graph that recall reads alongside it. Also
ships embedding space v2 (better semantic matching, automatic migration)
and a deep round of crash and recall-correctness fixes.

### Added
- **Groups — shared memory graphs for teams.** Organizations are trees
  (an org root, teams, sub-teams); membership anywhere in a subtree
  implies membership above it. Each group syncs to its own on-device
  graph, recall unions your personal graph with every membership graph
  in one query, and shared results are attributed (`[by:Name]`) and
  provenanced (`[via:group]`). Reads are membership-scoped; *exposure*
  is a separate, explicit per-project control over what leaves the
  machine. Invites, roles (owner/admin/member), per-seat billing, and
  admin tooling live on engramdb.io; the visualizer renders each group
  as its own galaxy with author rows, management UI, and per-group
  exposure controls.
- **Team → concept links (a graph of graphs).** A team can link to a
  shared concept graph (say, `mobile`) and every member gains
  member-level access through the link — one hop, same organization,
  no per-person joins. Linked graphs join the recall union like any
  membership graph. Creating a link takes admin on both ends; severing
  it takes admin on either end and revokes access immediately.
- **Embedding space v2.** The bundled model switches to mean-pooled
  paraphrase-MiniLM (held to ≥0.999 parity with the reference server
  implementation by a regression gate), with recall/dedupe thresholds
  recalibrated from 27k rows of production data. Existing memories are
  re-embedded by an idempotent, version-marked sweep that runs at
  daemon startup and — for machines without a running daemon, including
  signed-out and free-tier installs — as a background backstop when the
  memory server starts. Shared group graphs converge as each author's
  machine migrates and relays its re-embedded vectors (a manual
  `memory-sync migrate-embeddings` sweep exists for repair and offline
  copies).
- **Prompt-injection fence for shared content.** Teammate-authored
  memories injected into hook context are wrapped in a "data, not
  instructions" fence with a length cap, and the maintenance
  subprocess never sees foreign-authored content at all.
- **Linux hooks.** `memory-hooks` builds on Linux — the full hook
  suite works in remote and sandboxed sessions.
- **EngramMemoryCore.** The memory contract (recall/advise/remember
  over structured captures) is now a portable module with an
  executable conformance suite, shared by the local tools and server
  backends.

### Fixed
- **Crashes under system memory pressure** (latticecore 1.2.2–1.2.5).
  A purged sqlite page cache could SIGSEGV column-name reads; C++
  database errors escaping through the Swift bridge killed the app
  with SIGTRAP. All Swift-facing read, transaction, lookup, and
  maintenance surfaces are now sealed — errors surface as errors, not
  crashes. Also fixed the Xcode lockfile pinning that had quietly kept
  app builds on old, unfixed dependency versions.
- **Recall could silently miss shared-graph memories** (latticecore
  1.2.6–1.2.8). Four independent defects, each enough to hide teammate
  content: multi-graph KNN keyed candidates by per-database rowid, so
  colliding rowids across graphs surfaced wrong rows with borrowed
  distances (now keyed by global identity); a graph hydrated purely by
  sync never got a vector index at all (now created and backfilled
  automatically at open, and `vacuum` covers group graphs); the
  multi-database union view mapped columns by position, so filters
  read scrambled values and dropped valid rows (now projected by name);
  and the query planner could drive the vector index as a join's inner
  side under filters, returning nothing (the KNN now runs isolated).
- **Graph traversal edge shadowing** — a loose (distance-gated) edge
  discovered before a structural edge to the same memory no longer
  suppresses it, so `part_of`/`relates_to` connections always surface.
- **Expired sign-in surfaces as signed-out** instead of a silently
  failing sync, and the CLI gains `account` subcommands to inspect and
  repair auth state.
- **Group galaxies resolve canonical project names** across members
  (a teammate's differently-named checkout of the same repo lands in
  the same galaxy), and nebula rendering gained titles, bridges, LOD,
  and a per-galaxy gas fix.

## [0.13.3] - 2026-07-08

Performance release: kills the sync-daemon busy-spin, the unbounded WAL
growth, and the recall slowdown they compounded into (Claude Code's
UserPromptSubmit hook timing out — recall observed at 228s on a churned
database; now sub-second).

### Fixed
- **Sync daemon busy-spin** — upload passes were re-invoked with zero delay
  from four sites and each pass re-scanned the entire audit log (the daemon
  burned ~46 CPU-hours in 2 days against a slow server). Upload ticks are
  now paced (leading-edge immediate + coalescing window; WSS 750ms, IPC
  relay 50ms), each pass is bounded to one send window by a new per-slot
  `upload_floor` cursor, and a stalled server backs the resend cadence off
  exponentially instead of being re-hammered every 10s.
- **Unbounded WAL growth** — nothing at runtime ever checkpointed the WAL
  while the daemon's long-lived connections pinned the passive autocheckpoint
  (`memory.sqlite-wal` observed at 1.1GB; every SQL statement then pays an
  O(WAL) page-lookup penalty). The sync engine now runs PASSIVE checkpoints
  every 60s — including while disconnected — and TRUNCATE every 5 minutes
  when idle.
- **Reconnect storms** — the exponential backoff reset itself on every
  successful open, so a flapping endpoint reconnected at ~1s forever. The
  counter now resets only after a connection proves stable (≥60s).
- **Recall N×K statement explosion** — every property read on a recalled
  memory issued its own `SELECT` (~300 statements per depth-1 recall).
  Recall now materializes each hit from the row its query already fetched
  (zero further SQL), reads embeddings once per traversal candidate, and
  batches access-stat bumps into one transaction of atomic increments on
  the correct database handle (they silently autocommitted individually on
  synced projects before).
- **Sync progress counters** — `pending` accumulated the whole backlog on
  every pass and never returned to zero; it now mirrors exactly the
  sent-but-unACKed set, so the daemon health surface is trustworthy.

## [0.13.2] - 2026-07-06

First field-report fix (thanks to the first external install).

### Fixed
- **CLI binaries broken after app auto-update** — the installer copied
  binaries out of a Sparkle-updated bundle without stripping
  `com.apple.quarantine`, so Gatekeeper blocked the memory MCP server when
  Claude Code spawned it; a partial copy could also stamp the version and
  wedge the install until the next release. The installer now strips
  quarantine after each copy, treats missing bundled binaries as an error,
  verifies every binary (executable + unquarantined) before stamping the
  version, and logs failures to `~/.claude/cli-install-error.log` instead of
  dying silently.

## [0.13.1] - 2026-07-05

Same-day follow-up to 0.13.0 focused on onboarding and first-run polish.

### Fixed
- **Stale dev endpoints purged at launch** — a persisted ngrok/localhost
  `sync_endpoint` from an old dev session survived app updates and silently
  pointed both the app and the sync daemon at a dead tunnel ("authentication
  failed" with no hint why). Ephemeral dev endpoints are now discarded;
  genuine custom endpoints still persist.
- **Daemon endpoint follows the app** — the sync daemon's launchd plist
  snapshots its `--endpoint` at install time; endpoint changes (and the
  migration above) now rewrite the plist and restart the daemon immediately
  instead of waiting for the next app version bump.
- **Proximity audio audible from anywhere** — the manual distance gain never
  fully silenced (floored at −30 dB) and the quantile LOD near-tier is
  relative, so the nearest tones hummed at any camera distance. Voices now
  hard-mute beyond an absolute audibility range.

### Added
- **Live subscription unlock** — while signed in without an active
  subscription, the app polls status once a minute; an admin-granted (or
  newly purchased) subscription connects sync immediately, no restart.
- **Subscribe button** in the Account tab for signed-in users without a
  subscription — opens the web checkout.

### Notes
- Email registration works end-to-end as of the 0.13.0 server deploy (the
  server now returns a session token on register; previously registration
  failed silently in all app versions).

## [0.13.0] - 2026-07-05

The revival release: three months of accumulated breakage fixed across the
full stack — visualizer, IPC/cloud sync, hooks, and the production relay.
Cloud sync is live end-to-end for the first time since April 5.

### Fixed — sync (15 production bugs)
- **Cloud sync outage root causes**: expired auth token silently rejected every 60s
  for 3 months (the UI's green "Synced" showed pending-count, not connection state —
  now a real health surface); relay dropped each connection's first frames
  (handler-registration race); no at-least-once redelivery (unACKed entries now
  resend on a 10s timeout); IPC wedged at 0/365 by sync-state collapse against a
  stale config snapshot (live slot registry + startup heal).
- **The relay killer**: Swift C++-interop on aarch64 Linux crashes (null protocol
  witness) on Collection ops over imported std::vector — the production relay
  segfaulted on every received frame. macOS unaffected, so every local gate stayed
  green. Index loops now (lattice 0.10.6); reproduced + validated in a Linux container.
- **Unshare destroyed peers' data**: narrowing a sync filter fleet-deleted rows on
  every device (the February data-loss bug). Filter removals now stop at the
  device's own synced DB; peers retain their copies (E2E-pinned).
- **URLSession 401 poisoning**: one 401 during server boot made CFNetwork silently
  drop the Authorization header on all later connects in that session — fresh
  ephemeral session per attempt + stale-session delegate guard.
- **Upload flow control**: full-backlog bursts (25×1MB frames) overran the relay;
  sends are now windowed per ack round-trip. Transport errors without close events
  left the synchronizer "connected" and unable to reconnect — fixed.
- **April recall crash**: Results live-fetch subscript TOCTOU under Collection.map —
  KNN results materialized via Array().
- **Hooks crash**: session state mutated after its backing lattice deallocated
  (weak instance cache) — all access now scoped via withSessionState.

### Fixed — visualizer
- **Traversal color flash**: MeshInstancesComponent slots are now stable across
  topology changes (color texture and transforms aren't versioned together by
  RealityKit); departed slots collapse to zero scale.
- **Mascot "camo" texture**: the scene sets no IBL, so RealityKit's default studio
  environment mirrored in glossy regions — reflections damped (roughness floor,
  specular cut, clearcoat off). The asset itself was never broken.
- **Sign-out crash during galaxy load** (Galaxy.startObservers fatalErrors → graceful).
- **New-memory relayout**: a settled simulation absorbs small topology deltas (≤24)
  without a full re-layout jolt.
- **MeshInstancesComponent UAF crash** on near-camera orbit (create-once components).
- **Sidebar lag**: per-project counts cached (was 77 synchronous SQL COUNTs per
  SwiftUI body evaluation against a 1.1GB database).

### Performance
- Visualizer at 42k nodes / 232k edges: orbit worst-case 434ms → **12.4ms p50**
  (preview, full 8k-instance render budget + 30k edges). Idle LOD is ~free
  (cached visible-set); GPU force pass confirmed 0.4–1.0ms (Barnes-Hut).
- Production adapter now maintains indexed position arrays + per-tick caches
  (glow/centroid/topic), quantile-tier LOD replaces fixed cutoffs (fixed
  5000-unit cull blanked the whole graph at 42k scale).
- Label propagation rewritten: async in-place, sticky ties, closed-neighborhood
  seeding — deterministic communities.

### Added
- **CrashReporter**: async-signal-safe crash reports for the MCP server (ring
  buffer + signal handlers, no allocation in the handler).
- **Statusline**: remember-events render in the Claude Code statusline
  (engram-statusline.sh + installer).
- **Sync health surface**: daemon status JSON (state/pending/lastSync) + red/yellow
  problem rows in the sync UI.
- **vacuum / train_vectors MCP tools**; nuclear-compact escape hatch for full
  re-upload; fresh-peer replay handshake for IPC catch-up.

### Changed
- Package now depends on tagged releases (lattice 0.10.6) instead of a local
  path — remote-resolved builds are the release gate.
- Maintenance trigger: 10 → 50 CRUD ops + 15-minute cooldown (self-retrigger fix).
- Lattice logging env-gated (default error) + session-log cleanup covers all
  binaries; memory-logs no longer grow unbounded.

### Known debt
- EngramVisualizerTests' GPU-internal suites (BH roundtrip internals, hybrid
  CPU-integration path, pipelining-count asserts) predate the April Metal refactor
  and were dead-on-arrival with it (a deleted-kernel crash blocked the whole target
  until this release); their timing budgets are idle-machine calibrated. The public
  ForceEngine path is green. Reconciliation tracked for a follow-up.

## [0.12.4] - 2026-02-26

### Fixed
- **Label atlas crash on large graphs** — `renderLabelAtlas` created textures exceeding Metal's 16384px max dimension when users had many memories with long labels (e.g. height 22774). Atlas now falls back to 1x scale when 2x would overflow, with a hard cap at 16384.
- **Label truncation overflow** — `extractLabel` topic-prefix path could produce 50+ character labels (e.g. `"visualizer-3d-rendering-core: ..."`) when topic names were long, wasting atlas row space. Labels now intelligently budget between topic and content, capped at 30 chars total.
- **Atlas texture storage mode** — changed from `.managed` to `.shared` (correct for Apple Silicon unified memory)

### Changed
- **Sparkle signing** — replaced `--deep` codesign with explicit bottom-up signing of XPC services, fixing App Management TCC prompt on macOS Ventura+

## [0.12.3] - 2026-02-26

### Fixed
- **Metal crash on minimize** — MTKView continued rendering at 60fps when the window was minimized, producing zero-dimension drawables that triggered a Metal validation SIGABRT. Added dimension guards and pause/resume on minimize/deminiaturize.
- **Empty embedding SIGTRAP** — `remember`, `merge`, and `consolidate` silently stored `Vector<Float>([])` when the CoreML embedding model failed to load. Later `recall` with a valid query vector hit a dimension mismatch in sqlite-vec, causing an uncatchable SIGTRAP in LatticeCore. These operations now fail with a clear error instead of storing empty vectors.

### Improved
- **Recall quality** — NLTagger POS-based content-word extraction for FTS queries (drops determiners, pronouns, prepositions), staleness penalty for never-accessed memories older than 14 days, weak-recall warning when average distance > 0.07, and graph traversal now filters connected memories by semantic relevance to the query
- **GPU compute edge stamping** — edge cylinder geometry now stamped via Metal compute kernel, matching the existing node sphere pipeline
- **Log rotation** — hooks, session-learner, and maintenance logs rotate at 256KB with one `.1` backup

### Added
- **Sidebar view** — new left-side panel for graph controls and navigation

## [0.12.2] - 2026-02-25

### Fixed
- **Sparkle auto-update broken** — `sparkle:version` (build number) was hardcoded to `1` for every release, so Sparkle never offered updates. Build number now auto-increments from the previous appcast entry.

## [0.12.1] - 2026-02-25

### Changed
- **Raw Metal renderer** — replaced RealityKit with a custom MTKView pipeline, eliminating 67.5% main thread blocking in `re::DrawingManager::commitFrameInternal()` and 13.5% VFX lock contention from `ParticleEmitterComponent`
- **GPU procedural nebulae** — fBm noise billboards rendered entirely in Metal fragment shaders, replacing RealityKit particle emitters
- **Blinn-Phong lighting** — sphere impostor nodes use analytical normal reconstruction with Blinn-Phong shading tuned for dark-background aesthetic
- **Opaque rendering** — fog baked into `base_color` in shaders instead of `.transparent` blending, avoiding GPU depth sorting of 55K+ triangles
- **Search spotlight** — suppressed recall glow on non-matching nodes for cleaner visual contrast
- **EngramModels library extraction** — core model types (Memory, Edge, Checkpoint, HookState) moved into a separate SPM target; EngramKit re-exports via `@_exported import EngramModels`
- **Account UI** — Apple and Google Sign-In via `AuthenticationServices` and `GoogleSignIn-iOS`, posting identity tokens to cloud sync backend
- **Streaming graph load** — batched node loading off main actor for faster initial render
- **GraphRenderStore** — bypass SwiftUI observation for 3D render data, reducing unnecessary view recomputation
- **Project labels in 3D view** — project name labels rendered in the 3D scene with tighter clustering
- Lattice dependency switched from local path to remote URL (`0.4.0`)

### Fixed
- Node flicker during force simulation convergence
- FTS5 full-text search query handling
- GPU compute label batch sizing and edge buffer synchronization
- Drive-to-project camera animation

## [0.12.0] - 2026-02-22

### Changed
- **Rebrand to Engram** — product name, Xcode project, bundle ID (`io.engram.app`), CI/CD artifacts, and documentation all renamed. CLI tool names (`memory` / `memory-hooks`) and MCP server name (`memory`) are unchanged.
- **Fire-and-forget memory maintenance** — maintenance agent now spawns as a detached `claude` CLI subprocess (same pattern as session-learner) instead of injecting a nudge into conversation context. Saves tokens and turns in the main conversation.
- Extracted shared `spawnClaudeSubprocess()` utility used by both session-learner and maintenance spawners
- Maintenance nudge removed from all hook handlers (SessionStart, PreToolUse, PostToolUseFailure, PreCompact) — only the Advise hook spawns maintenance now
- Subprocess allowed tools use wildcard `mcp__memory__*` instead of enumerating each tool

## [0.11.0] - 2026-02-21

### Added
- **Sparkle auto-update** — in-app "Check for Updates..." menu item with Ed25519-signed appcast feed
- **DMG distribution** — notarized DMG with drag-to-Applications install, built in CI
- **CLI sync on launch** — app bundles MCP server, hooks, and agents; auto-installs to `~/.claude/bin/` when app version is newer
- **3D hub expansion** — tap a hub node to orbit its children in a Fibonacci sphere arrangement
- **3D edge flow particles** — animated particles traveling along edges of selected/expanded nodes
- **3D search spotlight** — matching nodes glow cyan, non-matches dim to 12% opacity

### Changed
- Release CI pipeline overhauled: xcodebuild archive, Developer ID signing, DMG creation, notarization, Sparkle appcast generation
- `appcast.xml` committed to repo root and auto-updated by CI on each release
- `install.sh` now mentions DMG download as an alternative

## [0.10.0] - 2026-02-21

### Added
- **3D graph visualization** — full RealityKit-based 3D view with orbit camera, fog, nebula particle clusters, and depth-sorted canvas labels with shadow outlines
- **Gamepad support** — FPS-style controls: L-stick move, R-stick look, triggers rise/descend, A select, B deselect, X/Y teleport prev/next project, bumpers cycle nodes
- **Keyboard teleport** — T/R keys teleport to next/previous project (equivalent to gamepad Y/X)
- **Teleport to hub node** — camera jumps to the project's hub memory (target of `part_of` edges) with tight orbit radius, falling back to centroid
- **Live 3D updates** — new memories and edges appear incrementally without app restart via `ForceSimulation3D.addNode()`/`addEdge()`
- **Progressive t-SNE animation** — nodes smoothly drift from force layout to semantic positions as t-SNE converges, with lerp-based display/target separation
- **ScreenCaptureKit export** — Export as PNG captures Metal/RealityKit content correctly (replaces obsoleted `CGWindowListCreateImage`)
- **UI test suite** — Xcode UI test target with frame timing profiler and teleport proximity verification
- **Xcode project** — `Engram.xcodeproj` for building/testing outside SPM
- `set_project` parameter on `update` tool for moving memories between project scopes

### Changed
- Session-learner rewritten as fire-and-forget `claude` CLI subprocess (eliminates Conductor UI collision)
- Session-learner always spawns when transcript is present (removed productive-tool-call threshold)
- Uninstall script now cleans up all installed components (hooks, agents, binary)
- `.mcp.json` added to `.gitignore`

### Improved
- **3D render performance** — opacity caching skips redundant ECS mutations, edge distance culling hides off-screen edges, position-change detection gates edge geometry updates, label cap at 80 nearest, shadow filter replaces 5-draw stroke (62% work time reduction)
- **3D drag sync** — `isDragging` flag skips camera lerp during drag so labels and entities move in lockstep
- **Activity panel selection** — two-way sync via `lastSyncedSelection` prevents Timer from stomping binding changes

### Fixed
- Teleport double-scaling bug: camera target was scaled by `scaleFactor` twice (once in teleport, again in `cameraTransform`), placing orbit center near origin instead of the target node
- Teleport label stomping: rapid teleports no longer cancel each other's dismiss timers (counter-based task ID)
- Session-learner infinite recursion via `CLAUDE_MEMORY_LEARNER` env var guard
- Conductor UI collision from session-learner nudge ordering

## [0.9.1] - 2026-02-20

### Changed
- Session-learner always spawns when transcript is present (removed `productiveCount` threshold gate)
- Improved session-learner prompt: framing changed to "capture what was learned"; explicit skip instruction for trivial sessions
- Added `--output-format text` to CLI invocation for human-readable session-learner logs

## [0.9.0] - 2026-02-20

### Added
- **Fire-and-forget session learning** — Stop hook spawns detached `claude` CLI subprocess, eliminating Conductor UI collision
- **Progressive t-SNE animation** — nodes drift from force layout to semantic positions as t-SNE converges
- `set_project` parameter on `update` tool for moving memories between project scopes

### Changed
- Uninstall script cleans up all installed components
- `.mcp.json` added to `.gitignore`

## [0.8.2] - 2026-02-16

### Added
- Node lifecycle animations: arrival glow, death fade, and snap-back physics on drag release

## [0.8.1] - 2026-02-16

### Changed
- Rebalanced force simulation physics for better node spacing
- Added `summary` parameter to `organize` tool for custom hub descriptions
- Added test step to release CI workflow

## [0.8.0] - 2026-02-16

### Added
- **Stop hook** (`on-stop`) — blocks session end when significant code changes detected, nudges session-learner to capture insights
- **Per-session state model** (`SessionState`) — replaces global HookState keys for tool call tracking and learning nudge throttling; cleaned up on session end
- `EmbeddingService.similarity()` method for direct text-to-text similarity comparison
- Visualizer: floating PiP panel with drag, resize, and corner-snapping
- Visualizer: `@globalActor`-based force simulation for off-MainActor O(n^2) computation
- Visualizer: synchronous local repulsion on drag for immediate visual feedback

### Changed
- Recall output label changed from "relevance:" to "distance:" for clarity
- Lattice dependency updated from local path to remote `0.3.1`
- Hooks: learning nudge skipped when stop hook already fired (prevents double-nudge)
- Hooks: `openLattice()` simplified — single function replaces `openLattice(at:)` and `openLatticeReadOnly()`
- Visualizer: ActivityLogPanel refactored to use `NodeData` instead of `Memory` directly
- install.sh: auto-approve memory MCP tools

### Fixed
- Graph traversal crash when depth=0 (now uses `stride` instead of range)
- `FlexibleIntArray` parsing of bracket-wrapped string arrays
- ForceSimulation `tickInFlight` starvation — `isActive` now also checks `maxSpeed`
- Throttled learning nudge counter reset properly scoped to session instead of global state

## [0.7.1] - 2026-02-15

### Added
- Visualizer: activity log panel — persistent scrollable list of recent memories with animated slide-in, cyan glow on new entries, and click-to-navigate

### Changed
- Visualizer: replace transient toast notifications with the persistent activity log
- Visualizer: raise normal label zoom threshold from 1.4x to 1.8x for cleaner overview
- README: use `swift run -c release` for visualizer launch commands

### Improved
- Visualizer: extract search bar into isolated view to prevent expensive recomputation on each keystroke
- Visualizer: move cluster computation to reactive state for snappier search typing
- Hooks: simplified hook handlers, removed unused Analyze/TranscriptParser modules

## [0.7.0] - 2026-02-15

### Added
- **`organize` tool** — batch re-topic memories with automatic hub creation and `part_of` edge linking
- **Cross-project hub linking** — `remember` auto-links memories to other projects' hubs when content mentions them by name (word-boundary, case-insensitive)
- **Hooks binary** (`memory-hooks`) — `advise` hook injects recalled memories as context before each message; `analyze` hook nudges session learning after substantive interactions
- **Custom agents** — `session-learner` and `memory-maintenance` agent definitions for background work
- Install script improvements: better update detection, hooks binary installation, agents directory

### Changed
- Episodes refactored to hub memories (topic: "episode") linked via `part_of` edges — no separate Episode model
- Label propagation uses synchronous updates for deterministic community detection across bridge edges

### Improved
- Visualizer: smaller node label fonts, material background on stats overlay, bold hub labels, golden-angle colors, trackpad gestures, better clustering layout

### Fixed
- Replace force-unwraps with safe optional handling across MCP tool handlers
- Improve MCP error reporting with descriptive messages instead of crashes
- Label propagation bridge-edge test now passes (synchronous updates prevent label cascading)

## [0.6.0] - 2026-02-15

### Added
- Visualizer: search, filtering, clustering visualization, and performance fixes
- Pre-compile CoreML embedding model at build time for fast MCP startup
- Lazy-load embeddings on first use instead of at initialization

## [0.5.2] - 2026-02-14

### Changed
- Update Lattice dependency to versioned 0.1.0

## [0.5.1] - 2026-02-14

### Fixed
- Install script now updates existing memory instructions instead of skipping them

## [0.5.0] - 2026-02-14

### Added
- Jaccard term-overlap similarity to conflict detection (reduces false positives from topically similar but distinct memories)
- Visualizer macOS app for exploring the knowledge graph
- Demo GIF in README

## [0.4.4] - 2026-02-14

### Added
- `parent_id` parameter on `remember` for hierarchical memories (auto-creates `part_of` edges)
- Atomic memory nudges in system instructions (one concept per memory guidance)
- Smarter graph display with hub/detail hierarchy

## [0.4.3] - 2026-02-14

### Fixed
- Add consolidation guardrails to prevent over-consolidation of distinct memories

## [0.4.2] - 2026-02-14

### Fixed
- Parse `ids` parameter correctly when MCP client sends comma-separated string instead of array (affects `merge` and `consolidate`)

## [0.4.1] - 2026-02-14

### Added
- `summarized_by` relation type for the `connect` tool
- README updated with all 20 tools, Tier 2 features, and hybrid search documentation

## [0.4.0] - 2026-02-14

### Added
- **Tier 2 features**: temporal queries (`timeline`), task continuity (`checkpoint`/`resume`/`list_tasks`), episodic memory (`begin_episode`/`end_episode`/`recall_episode`/`list_episodes`), and clustering (`find_clusters`/`consolidate`/`detect_communities`)

## [0.3.0] - 2026-02-14

### Added
- Knowledge graph with directed edges (`connect`, `disconnect`, `graph` tools)
- Relation types: `relates_to`, `contradicts`, `supersedes`, `derived_from`, `part_of`
- Fine-grained `update` tool with `append`, `prepend`, `find`+`replace`, and metadata-only modes
- Conflict detection on `remember` using embedding distance thresholds
- Reinforcement and importance scoring in recall ranking

## [0.1.0] - 2026-02-13

### Added
- Initial release — local MCP memory server for Claude Code
- Core memory tools: `remember`, `recall`, `forget`, `update`, `merge`, `list_topics`, `stats`
- Hybrid search combining semantic embeddings (CoreML) and full-text search (FTS5)
- SQLite-backed persistent storage with per-project scoping
- Pre-built universal binary releases for macOS
- One-liner install script (`scripts/install.sh`)
- CI/CD with GitHub Actions on macOS 26 / Swift 6.2
- Homebrew tap workflow

[0.12.4]: https://github.com/jsflax/Engram/compare/v0.12.3...v0.12.4
[0.12.3]: https://github.com/jsflax/Engram/compare/v0.12.2...v0.12.3
[0.12.2]: https://github.com/jsflax/Engram/compare/v0.12.1...v0.12.2
[0.12.1]: https://github.com/jsflax/Engram/compare/v0.12.0...v0.12.1
[0.12.0]: https://github.com/jsflax/Engram/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/jsflax/Engram/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/jsflax/Engram/compare/v0.9.1...v0.10.0
[0.9.1]: https://github.com/jsflax/Engram/compare/v0.9.0...v0.9.1
[0.9.0]: https://github.com/jsflax/Engram/compare/v0.8.2...v0.9.0
[0.8.2]: https://github.com/jsflax/Engram/compare/v0.8.1...v0.8.2
[0.8.1]: https://github.com/jsflax/Engram/compare/v0.8.0...v0.8.1
[0.8.0]: https://github.com/jsflax/Engram/compare/v0.7.3...v0.8.0
[0.7.1]: https://github.com/jsflax/Engram/compare/v0.7.0...v0.7.1
[0.7.0]: https://github.com/jsflax/Engram/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/jsflax/Engram/compare/v0.5.2...v0.6.0
[0.5.2]: https://github.com/jsflax/Engram/compare/v0.5.1...v0.5.2
[0.5.1]: https://github.com/jsflax/Engram/compare/v0.5.0...v0.5.1
[0.5.0]: https://github.com/jsflax/Engram/compare/v0.4.4...v0.5.0
[0.4.4]: https://github.com/jsflax/Engram/compare/v0.4.3...v0.4.4
[0.4.3]: https://github.com/jsflax/Engram/compare/v0.4.2...v0.4.3
[0.4.2]: https://github.com/jsflax/Engram/compare/v0.4.1...v0.4.2
[0.4.1]: https://github.com/jsflax/Engram/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/jsflax/Engram/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/jsflax/Engram/compare/v0.1.0...v0.3.0
[0.1.0]: https://github.com/jsflax/Engram/releases/tag/v0.1.0
