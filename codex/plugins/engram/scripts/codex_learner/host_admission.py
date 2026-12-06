"""Automatic per-task frontiers for one explicitly enabled local Codex host.

The user's installation enables this host policy, not a task allowlist. A task's
first observed event records EOF and never backfills existing history. Subsequent
Stop and automatic PreCompact events can learn only appended visible messages.
Local metadata is provenance, not authentication against the account owner.
"""
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import uuid

from . import admission, file_identity
from .transcript import inspect_rollout, _metadata_from_line

MODE = "host_sessions_v1"
MODE_V2 = "host_sessions_v2"
MODES = (MODE, MODE_V2)
OBSERVE_EVENTS = {"SessionStart", "UserPromptSubmit", "PreInvocation", "SubagentStart", "SubagentStop", "Stop", "PreCompact", "SessionEnd"}
LEARN_EVENTS = {"Stop", "SubagentStop", "PreCompact"}
AGY_CLI_VERSION = "antigravity-transcript-v1"
AGY_VARIANTS = ("antigravity", "antigravity-cli", "antigravity-ide")


def mode(root):
    raw, _ = admission._owned_bytes(root / "admission.json", private=True)
    return admission._json(raw).get("mode") in MODES


def is_v2(value):
    return value.get("mode") == MODE_V2


def policy(root):
    root = admission._canonical(str(root))
    info = admission._directory(root)
    admission._require(not info.st_mode & 0o077, "state_directory_not_private")
    raw, _ = admission._owned_bytes(root / "admission.json", private=True)
    value = admission._json(raw)
    admission._require(set(value) == {"schema_version", "mode", "enabled", "activation_id", "cutoff",
                                      "state_dir", "sessions_dir"}, "invalid_host_policy_schema")
    admission._require(type(value["schema_version"]) is int
                       and ((value["schema_version"], value["mode"]) in ((1, MODE), (2, MODE_V2))),
                       "unsupported_policy")
    admission._require(value["enabled"] is True, "inactive")
    admission._uuid(value["activation_id"], 4)
    admission._require(admission._timestamp(value["cutoff"]) <= datetime.now(timezone.utc), "future_cutoff")
    admission._require(value["state_dir"] == str(root), "state_dir_mismatch")
    admission._bound_directory(value["sessions_dir"], stable_identity=is_v2(value))
    return value, raw


def _agy_brain_roots():
    roots = []
    seen = set()
    override = os.environ.get("ENGRAM_AGY_BRAIN_DIR", "").strip()
    if override:
        candidates = [Path(p).expanduser() for p in override.split(":") if p.strip()]
    else:
        home = Path.home()
        candidates = [home / ".gemini" / variant / "brain" for variant in AGY_VARIANTS]
    for candidate in candidates:
        try:
            resolved = candidate.resolve(strict=True)
        except OSError:
            continue
        if str(resolved) not in seen and resolved.is_dir():
            seen.add(str(resolved))
            roots.append(resolved)
    return roots


def _matching_agy_brain(path: Path):
    for brain in _agy_brain_roots():
        if path.is_relative_to(brain):
            return brain
    return None


def _agy_origin(value, payload, path: Path, brain: Path):
    sid = payload.get("session_id")
    stable = is_v2(value)
    admission._directory(brain)
    parts = path.relative_to(brain).parts
    admission._require(len(parts) == 4 and parts[1:] == (".system_generated", "logs", "transcript.jsonl"),
                       "invalid_rollout_layout")
    canonical_sid = parts[0]
    admission._uuid(canonical_sid, (4, 7))
    admission._require(sid == canonical_sid, "metadata_session_mismatch")
    admission._require(payload.get("agent_id") in (None, canonical_sid), "metadata_agent_mismatch")
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK
    with os.fdopen(os.open(path, flags), "rb") as stream:
        info = os.fstat(stream.fileno())
        admission._require(stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid(),
                           "file_not_owned_regular")
        identity = file_identity.capture_fd(stream.fileno()) if stable else None
        first_line = stream.readline(admission.MAX_BYTES + 1) if info.st_size > 0 else b""
        if stable:
            admission._require(file_identity.capture_fd(stream.fileno()) == identity,
                               "transcript_identity_changed")
            after = os.fstat(stream.fileno())
            current = admission._canonical(str(path)).stat(follow_symlinks=False)
            admission._require((after.st_dev, after.st_ino, after.st_uid, after.st_mode)
                               == (info.st_dev, info.st_ino, info.st_uid, info.st_mode)
                               == (current.st_dev, current.st_ino, current.st_uid, current.st_mode),
                               "transcript_identity_changed")
    if first_line:
        admission._require(len(first_line) <= admission.MAX_BYTES and first_line.endswith(b"\n"),
                           "initial_metadata_incomplete")
        record = admission._json(first_line)
        admission._require("engram-session-learner" not in str(record.get("source", "")),
                           "learner_transcript")
    project = admission._canonical(payload.get("cwd"))
    project_binding = admission._directory_binding(project, stable_identity=stable)
    admission._require(payload.get("cwd") == str(project), "project_mismatch")
    birth = getattr(info, "st_birthtime", info.st_ctime)
    created_us = max(0, int(round(float(birth) * 1_000_000)))
    created = datetime(1970, 1, 1, tzinfo=timezone.utc) + timedelta(microseconds=created_us)
    now = datetime.now(timezone.utc)
    if created > now:
        created = now
    transcript_binding = {"identity": identity} if stable else {"device": info.st_dev, "inode": info.st_ino}
    return {"session_id": canonical_sid, "transcript_path": str(path), **transcript_binding,
            "uid": info.st_uid, "initial_meta_bytes": 0,
            "initial_meta_sha256": hashlib.sha256(b"").hexdigest(), "source": "antigravity",
            "cli_version": AGY_CLI_VERSION, "origin_metadata_timestamp": admission._utc(created),
            "project": project_binding}


def _origin(value, payload):
    sid = payload.get("session_id")
    path = admission._canonical(payload.get("transcript_path"))
    brain = _matching_agy_brain(path)
    if brain is not None:
        return _agy_origin(value, payload, path, brain)
    stable = is_v2(value)
    sessions = admission._bound_directory(value["sessions_dir"], stable_identity=stable)
    admission._require(path.is_relative_to(sessions), "transcript_outside_sessions")
    parts = path.relative_to(sessions).parts
    admission._require(len(parts) == 4 and re.fullmatch(r"\d{4}/\d{2}/\d{2}", "/".join(parts[:3])),
                       "invalid_rollout_layout")
    raw, info, identity = admission._owned_bytes_record(path, first_line=True, stable_identity=stable)
    record = admission._json(raw)
    meta = record.get("payload")
    admission._require(record.get("type") == "session_meta" and isinstance(meta, dict), "initial_metadata_required")
    canonical_sid = meta.get("id", meta.get("session_id"))
    admission._uuid(canonical_sid, 7)
    admission._require(re.fullmatch(r"rollout-" + re.escape("-".join(parts[:3]))
                       + r"T\d{2}-\d{2}-\d{2}-" + re.escape(canonical_sid) + r"\.jsonl", parts[3]) is not None,
                       "invalid_rollout_filename")
    # For v2, the metadata hash and fork-boundary interpretation use the very
    # same bytes from the FD that supplied the persistent identity.
    parsed = (_metadata_from_line(path, info, raw, len(raw), identity)
              if stable else inspect_rollout(path))
    admission._require(parsed.session_id == canonical_sid and parsed.fork_boundary_known, "unknown_inherited_boundary")
    if sid != canonical_sid:
        source = parsed.source if isinstance(parsed.source, dict) else {}
        subagent = source.get("subagent")
        spawn = subagent.get("thread_spawn") if isinstance(subagent, dict) else None
        admission._require(isinstance(spawn, dict) and bool(spawn.get("parent_thread_id"))
                           and sid in {parsed.parent_session_id, parsed.hook_session_id}, "metadata_session_mismatch")
    admission._require(payload.get("agent_id") in (None, canonical_sid), "metadata_agent_mismatch")
    source = meta.get("source")
    admission._require(isinstance(source, (str, dict)) and bool(source), "unqualified_source")
    admission._require("engram-session-learner" not in str(source), "learner_transcript")
    version = meta.get("cli_version")
    admission._require(isinstance(version, str) and 0 < len(version) <= 128, "unqualified_version")
    project = admission._canonical(meta.get("cwd"))
    project_binding = admission._directory_binding(project, stable_identity=stable)
    admission._require(payload.get("cwd") == str(project), "project_mismatch")
    created = admission._timestamp(meta.get("timestamp"))
    admission._require(created <= datetime.now(timezone.utc), "invalid_origin_time")
    transcript_binding = {"identity": identity} if stable else {"device": info.st_dev, "inode": info.st_ino}
    return {"session_id": canonical_sid, "transcript_path": str(path), **transcript_binding,
            "uid": info.st_uid, "initial_meta_bytes": len(raw),
            "initial_meta_sha256": hashlib.sha256(raw).hexdigest(), "source": source,
            "cli_version": version, "origin_metadata_timestamp": admission._utc(created),
            "project": project_binding}


def ensure_no_migration_hold(root, sid):
    """Any marker or unsafe marker path holds learning; its contents grant nothing."""
    admission._uuid(sid, (4, 7))
    parent = root / "migration-holds"
    try:
        info = parent.lstat()
    except FileNotFoundError:
        return
    except OSError as error:
        raise ValueError("admission_migration_held") from error
    admission._require(stat.S_ISDIR(info.st_mode) and info.st_uid == os.getuid()
                       and not info.st_mode & 0o077, "migration_held")
    try:
        (parent / (sid + ".json")).lstat()
    except FileNotFoundError:
        return
    except OSError as error:
        raise ValueError("admission_migration_held") from error
    raise ValueError("admission_migration_held")


def _entry_path(root, sid):
    admission._uuid(sid, (4, 7))
    parent = root / "enrollments"
    admission._require(not parent.is_symlink(), "state_directory_symlink")
    if parent.exists():
        admission._directory(parent)
    path = parent / (sid + ".json")
    admission._require(not path.is_symlink(), "state_file_symlink")
    return path


def _validate_entry(root, value, payload):
    origin = _origin(value, payload)
    raw, _ = admission._owned_bytes(_entry_path(root, origin["session_id"]), private=True)
    entry = admission._json(raw)
    if is_v2(value) and "identity" not in entry and {"device", "inode"} <= set(entry):
        raise ValueError("admission_legacy_migration_required")
    admission._require(set(entry) == set(origin) | admission.FRONTIER_FIELDS | {"captured_at", "activation_id"},
                       "invalid_enrollment_schema")
    admission._require(entry["activation_id"] == value["activation_id"], "enrollment_activation_changed")
    admission._require(all(entry[key] == item for key, item in origin.items()), "enrollment_origin_changed")
    captured = admission._timestamp(entry["captured_at"])
    admission._require(admission._timestamp(value["cutoff"]) <= captured <= datetime.now(timezone.utc),
                       "invalid_capture_time")
    frontier = admission._frontier(origin, entry["frontier_offset"])
    admission._require(all(entry[key] == item for key, item in frontier.items()), "frontier_anchor_changed")
    return entry


def _private_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    path.chmod(0o700)
    return path


def _atomic_json(path: Path, value: object) -> None:
    _private_dir(path.parent)
    temp = path.with_name(path.name + "." + uuid.uuid4().hex + ".tmp")
    try:
        with temp.open("x", encoding="utf-8") as stream:
            os.chmod(temp, 0o600)
            json.dump(value, stream, ensure_ascii=False, indent=2)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


def _admission_digest(value: object) -> str:
    return hashlib.sha256(
        json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False, allow_nan=False).encode()
    ).hexdigest()


def _transcript_identity_fields(binding: dict) -> dict:
    if binding.get("mode") == MODE_V2:
        return {"identity": binding["identity"]}
    return {"device": binding["device"], "inode": binding["inode"]}


def _ensure_agy_session_state(root, value, policy_raw, entry):
    """Publish initial durable admission + cursor pair at the enrolled frontier."""
    sid = entry["session_id"]
    paths = admission.state_paths(root, sid)
    record_path, state_path = paths["admissions"], paths["sessions"]
    if record_path.exists():
        return
    admission._require(not state_path.exists() and not paths["pending"].exists(),
                       "unowned_existing_state")
    binding = {**entry, "cutoff": value["cutoff"],
               "policy_sha256": hashlib.sha256(policy_raw).hexdigest(),
               "state_dir": str(root), "mode": value["mode"]}
    state = {"session_id": sid, "transcript_path": binding["transcript_path"],
             **_transcript_identity_fields(binding),
             "offset": binding["frontier_offset"], "admission": binding,
             "recent_messages": [], "current_turn_id": None, "status": "enrolled_frontier"}
    record = {"binding": binding, "state_sha256": _admission_digest(state),
              "last_event": None, "processing": None}
    _atomic_json(record_path, record)
    _atomic_json(state_path, state)


def observe(root, payload):
    """Register a task at observed EOF; caller holds the root's enqueue lock.

    Returns (canonical task id, newly enrolled, fresh child eligible immediately). Existing entries are validated,
    never re-captured, even on SessionStart/resume/compaction or package upgrades.
    """
    value, policy_raw = policy(root)
    event = payload.get("hook_event_name")
    admission._require(event in OBSERVE_EVENTS, "unqualified_event")
    if event == "PreCompact":
        admission._require(payload.get("trigger") == "auto", "manual_compaction_not_enabled")
    origin = _origin(value, payload)
    path = _entry_path(root, origin["session_id"])
    if path.exists():
        entry = _validate_entry(root, value, payload)
        if origin.get("source") == "antigravity":
            _ensure_agy_session_state(root, value, policy_raw, entry)
        return origin["session_id"], False, False
    ensure_no_migration_hold(root, origin["session_id"])
    # Never adopt state from another admission or silently reset missing entries.
    for state_path in admission.state_paths(root, origin["session_id"]).values():
        admission._require(not state_path.exists(), "unowned_existing_state")
    parsed = inspect_rollout(origin["transcript_path"], stable_identity=is_v2(value))
    if is_v2(value):
        admission._require(parsed.identity == origin["identity"], "transcript_identity_changed")
    if origin.get("source") == "antigravity":
        # Starting Frontier Law: fresh SessionStart begins at byte 0; lazy
        # PreInvocation/Stop on an un-enrolled conversation captures current EOF.
        frontier_target = 0 if (event == "SessionStart" and not payload.get("lazy_enrollment")) else None
        frontier = admission._frontier(origin, frontier_target)
        entry = {**origin, **frontier, "captured_at": admission._utc(datetime.now(timezone.utc)),
                 "activation_id": value["activation_id"]}
        _atomic_json(path, entry)
        _ensure_agy_session_state(root, value, policy_raw, entry)
        return origin["session_id"], True, False
    # A newly spawned child can finish before any child-start hook exposes its
    # transcript. Its known inherited-history boundary keeps the initial visible
    # excerpt child-only, and the cutoff excludes pre-installation children.
    source = parsed.source if isinstance(parsed.source, dict) else {}
    subagent = source.get("subagent")
    spawn = subagent.get("thread_spawn") if isinstance(subagent, dict) else None
    fresh_child = (event == "SubagentStop" and isinstance(spawn, dict)
                   and bool(spawn.get("parent_thread_id")) and parsed.fork_boundary_known
                   and admission._timestamp(origin["origin_metadata_timestamp"]) >= admission._timestamp(value["cutoff"]))
    frontier = admission._frontier(origin, parsed.start_offset if fresh_child else None)
    entry = {**origin, **frontier, "captured_at": admission._utc(datetime.now(timezone.utc)),
             "activation_id": value["activation_id"]}
    _atomic_json(path, entry)
    return origin["session_id"], True, fresh_child


def check(root, request):
    ensure_no_migration_hold(root, request.get("session_id"))
    value, raw = policy(root)
    admission._require(request.get("event") in LEARN_EVENTS, "unqualified_event")
    if request["event"] == "Stop":
        admission._require(isinstance(request.get("turn_id"), str)
                           and re.fullmatch(r"[A-Za-z0-9_-]{1,100}", request["turn_id"]), "missing_or_invalid_turn")
    elif request["event"] == "PreCompact":
        admission._require(request.get("trigger") == "auto", "manual_compaction_not_enabled")
    payload = {"session_id": request.get("hook_session_id"), "transcript_path": request.get("transcript_path"),
               "cwd": request.get("hook_cwd"), "agent_id": request.get("session_id")}
    entry = _validate_entry(root, value, payload)
    admission._require(request.get("session_id") == entry["session_id"]
                       and request.get("cwd") == entry["project"]["path"], "session_or_project_mismatch")
    if is_v2(value):
        admission._require("device" not in request and "inode" not in request,
                           "invalid_transcript_binding")
        admission._require(file_identity.validate(request.get("identity")) == entry["identity"],
                           "transcript_identity_changed")
    else:
        admission._require(all(request.get(key) == entry[key] for key in ("device", "inode")), "transcript_identity_changed")
    return {**entry, "cutoff": value["cutoff"], "policy_sha256": hashlib.sha256(raw).hexdigest(),
            "state_dir": str(root), "mode": value["mode"]}


def enrollment_ids(root):
    parent = root / "enrollments"
    admission._require(not parent.is_symlink(), "state_directory_symlink")
    if not parent.exists():
        return []
    admission._directory(parent)
    result = []
    for path in parent.glob("*.json"):
        try:
            admission._uuid(path.stem, (4, 7))
        except ValueError:
            continue
        result.append(path.stem)
    return sorted(result)
