import EngramMemoryCore
import Foundation
import MCP

// MARK: - The MemoryService conformance (increment 1b)
//
// MemoryTools IS the lattice conformance of the memory contract. The MCP
// stdio server and the FoundationModels tools keep calling the Value-typed
// handlers directly (byte-identical behavior); this surface is what the
// HTTP transport, the contract suite, and future embedders program against.
//
// Adapter strategy: typed requests translate to the existing handlers'
// Value arguments; structured results come from the actor-isolated capture
// properties handleRecall/handleRemember populate at their return sites
// (safe: no suspension between their final write and the read here).

extension MemoryTools: MemoryService {

    nonisolated public var principal: Principal { identity.currentPrincipal() }

    nonisolated public var capabilities: Set<MemoryCapability> {
        var result: Set<MemoryCapability> = [.fileMaintenance, .episodes, .tasks, .clustering]
        if localMutationOperationsEnabled { result.insert(.localMutationOperationsV1) }
        return result
    }

    // MARK: Core reads

    public func recall(_ request: RecallRequest) async throws -> RecallResult {
        let captured = try await recallWithRows(request)
        return captured.result
    }

    private func recallWithRows(_ request: RecallRequest, bumpAccessStats: Bool = true) async throws
        -> (result: RecallResult, rows: [RecallRowBoundary]) {
        try prepareStorage()
        var args: [String: Value] = [
            "query": .string(request.query),
            "depth": .int(request.depth),
            "limit": .int(request.limit),
        ]
        if let project = request.project { args["project"] = .string(project) }
        if let topic = request.topic, !topic.isEmpty { args["topic"] = .string(topic) }
        let result = try await handleRecall(args, bumpAccessStats: bumpAccessStats)
        // Snapshot both captures together before returning across another
        // await; advice must never consult a later call's actor state.
        let hits = lastRecallHits.map { original in
            var hit = original
            if let sharedId = spokeResidentGroupId(hit.memory.id) {
                hit.sourceGraphId = sharedId
                hit.sourceGraphName = sharedGraphNames[sharedId]
            } else if let graphBinding {
                hit.sourceGraphId = graphBinding.graphId
                hit.sourceGraphName = graphBinding.displayName
            }
            return hit
        }
        return (RecallResult(hits: hits,
                             mode: lastRecallMode,
                             renderedText: Self.text(from: result)), lastRecallRows)
    }

    public func advise(_ request: AdviseRequest) async throws -> AdviseResult {
        // The hook pipeline, server-side: distill content words, recall,
        // wrap as the injection-ready section. Gate-less v1 — the server
        // runs once per agent event, not per keystroke-prompt; the
        // analytics loop is the tuner (plan §advise).
        let words = MemoryTools.extractContentWords(from: request.prompt)
        let query = words.isEmpty ? request.prompt : words.joined(separator: " ")
        var seenTopics = Set<String>()
        let cleanedTopics = (request.topics ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seenTopics.insert($0).inserted }
        if !cleanedTopics.isEmpty {
            var mergedHits: [RecallHit] = []
            var mergedText = ""
            var mergedRows: [RecallRowBoundary] = []
            var resolvedMode: RecallMode = .vector
            for t in cleanedTopics {
                let cap = try await recallWithRows(RecallRequest(
                    query: query, project: request.project, topic: t, depth: 0, limit: 5), bumpAccessStats: false)
                resolvedMode = cap.result.mode
                guard !cap.result.hits.isEmpty, cap.result.renderedText != "No memories found." else { continue }
                let baseOffset: Int
                if mergedText.isEmpty {
                    baseOffset = 0
                    mergedText = cap.result.renderedText
                } else {
                    baseOffset = mergedText.count + 2
                    mergedText += "\n\n" + cap.result.renderedText
                }
                mergedHits.append(contentsOf: cap.result.hits)
                mergedRows.append(contentsOf: cap.rows.map {
                    RecallRowBoundary(id: $0.id, markerEnd: baseOffset + $0.markerEnd)
                })
            }
            let combined = RecallResult(
                hits: mergedHits,
                mode: resolvedMode,
                renderedText: mergedText.isEmpty ? "No memories found." : mergedText
            )
            return Self.boundedAdvice(combined, rows: mergedRows, query: query, budget: request.budget)
        }
        let captured = try await recallWithRows(RecallRequest(
            query: query, project: request.project, topic: request.topic, depth: 0, limit: 5), bumpAccessStats: false)
        return Self.boundedAdvice(captured.result, rows: captured.rows,
                                  query: query, budget: request.budget)
    }

    /// Keep the exact query provenance and already-fenced recall prefix inside
    /// the overall block budget. Partial or omitted row IDs are not feedback.
    nonisolated static func boundedAdvice(_ recallResult: RecallResult,
                                         rows: [RecallRowBoundary],
                                         query: String, budget: Int) -> AdviseResult {
        guard !recallResult.hits.isEmpty,
              recallResult.renderedText != "No memories found." else {
            return AdviseResult(block: nil, memoryIds: [], mode: recallResult.mode, query: query, hits: [])
        }
        let budget = max(0, budget)
        let overhead = AdviseAssembly.memorySection(renderedRecall: "", query: query).count
        guard budget > overhead else {
            return AdviseResult(block: nil, memoryIds: [], mode: recallResult.mode, query: query, hits: [])
        }
        let available = budget - overhead
        var rendered = recallResult.renderedText
        var retainedCharacters = rendered.count
        if rendered.count > available {
            let suffix = "\n… (truncated)"
            let retained = String(rendered.prefix(max(0, available - suffix.count)))
            retainedCharacters = retained.count
            rendered = retained + String(suffix.prefix(available))
        }
        let visibleIds = rows.filter { $0.markerEnd <= retainedCharacters }.map(\.id)
        guard !visibleIds.isEmpty else {
            return AdviseResult(block: nil, memoryIds: [], mode: recallResult.mode, query: query, hits: [])
        }
        return AdviseResult(
            block: AdviseAssembly.memorySection(renderedRecall: rendered, query: query),
            memoryIds: visibleIds,
            mode: recallResult.mode, query: query,
            hits: recallResult.hits.filter { visibleIds.contains($0.memory.id) })
    }

    public func graph(_ request: GraphRequest) async throws -> GraphResult {
        try prepareStorage()
        // Resolve BEFORE rendering: a missing/hard-deleted id is a typed
        // notFound, not whatever prose the handler renders for it.
        guard let (root, _) = findMemory(id: request.id) else {
            throw MemoryServiceError.notFound(request.id)
        }
        let result = try handleGraph([
            "id": .string(request.id.uuidString),
            "depth": .int(request.depth),
        ])
        // v1: rendered text + root record; typed node/edge sets firm up as
        // handleGraph is decomposed (the transport only needs the text).
        return GraphResult(root: record(from: root), nodes: [], edges: [],
                           renderedText: Self.text(from: result))
    }

    // MARK: Core writes

    public func remember(_ request: RememberRequest) async throws -> RememberResult {
        try prepareStorage()
        var args: [String: Value] = [
            "content": .string(request.content),
            "is_private": .bool(request.isPrivate),
        ]
        if let topic = request.topic { args["topic"] = .string(topic) }
        if let project = request.project { args["project"] = .string(project) }
        if let source = request.source { args["source"] = .string(source) }
        if let importance = request.importance { args["importance"] = .int(importance) }
        if let parent = request.parentId { args["parent_id"] = .string(parent.uuidString) }
        if let days = request.expiresInDays { args["expires_in_days"] = .int(days) }
        if request.skipAutoConnect { args["skip_auto_connect"] = .bool(true) }
        lastRememberedId = nil
        let result = try await handleRemember(args)
        guard let id = lastRememberedId else {
            // Conflict-warning path: the handler declined to store.
            throw MemoryServiceError.invalidArguments(Self.text(from: result))
        }
        return RememberResult(id: id, message: Self.text(from: result),
                              embeddingPending: lastRememberedEmbeddingPending)
    }

    public func update(_ request: UpdateRequest) async throws -> ToolReply {
        try prepareStorage()
        var args: [String: Value] = ["id": .string(request.id.uuidString)]
        if let v = request.content { args["content"] = .string(v) }
        if let v = request.append { args["append"] = .string(v) }
        if let v = request.prepend { args["prepend"] = .string(v) }
        if let v = request.find { args["find"] = .string(v) }
        if let v = request.replace { args["replace"] = .string(v) }
        if let v = request.topic { args["topic"] = .string(v) }
        if let v = request.project { args["set_project"] = .string(v) }
        if let v = request.source { args["source"] = .string(v) }
        if let v = request.importance { args["importance"] = .int(v) }
        if let v = request.expiresInDays { args["expires_in_days"] = .int(v) }
        if let v = request.isPrivate { args["is_private"] = .bool(v) }
        if request.undelete { args["undelete"] = .bool(true) }
        return Self.reply(try await handleUpdate(args))
    }

    public func forget(_ request: ForgetRequest) async throws -> ToolReply {
        try prepareStorage()
        var args: [String: Value] = [:]
        if let id = request.id { args["id"] = .string(id.uuidString) }
        if let topic = request.topic { args["topic"] = .string(topic) }
        if let project = request.project { args["project"] = .string(project) }
        return Self.reply(try handleForget(args))
    }

    public func connect(_ request: ConnectRequest) async throws -> ToolReply {
        try prepareStorage()
        return Self.reply(try handleConnect([
            "from": .string(request.sourceId.uuidString),
            "to": .string(request.targetId.uuidString),
            "relation": .string(request.relation),
        ]))
    }

    public func disconnect(_ request: ConnectRequest) async throws -> ToolReply {
        try prepareStorage()
        return Self.reply(try handleDisconnect([
            "from": .string(request.sourceId.uuidString),
            "to": .string(request.targetId.uuidString),
            "relation": .string(request.relation),
        ]))
    }

    public func merge(ids: [UUID], content: String, topic: String?, project: String?) async throws -> ToolReply {
        try prepareStorage()
        var args: [String: Value] = [
            "ids": .array(ids.map { .string($0.uuidString) }),
            "content": .string(content),
        ]
        if let topic { args["topic"] = .string(topic) }
        if let project { args["project"] = .string(project) }
        return Self.reply(try await handleMerge(args))
    }

    // MARK: Rendered-text surface

    public func stats(project: String?) async throws -> ToolReply {
        try prepareStorage()
        return Self.reply(try handleStats(project.map { ["project": .string($0)] }))
    }

    public func listTopics(project: String?) async throws -> ToolReply {
        try prepareStorage()
        return Self.reply(try handleListTopics(project.map { ["project": .string($0)] }))
    }

    public func timeline(project: String?, groupBy: String?) async throws -> ToolReply {
        try prepareStorage()
        var args: [String: Value] = [:]
        if let project { args["project"] = .string(project) }
        if let groupBy { args["group_by"] = .string(groupBy) }
        return Self.reply(try handleTimeline(args.isEmpty ? nil : args))
    }

    public func beginEpisode(title: String, sessionKey: String?) async throws -> ToolReply {
        try prepareStorage()
        _ = sessionKey  // lattice conformance: one session per process (CLI)
        return Self.reply(try await handleBeginEpisode(["title": .string(title)]))
    }

    public func endEpisode(summary: String?, sessionKey: String?) async throws -> ToolReply {
        try prepareStorage()
        _ = sessionKey
        var args: [String: Value] = [:]
        if let summary { args["summary"] = .string(summary) }
        return Self.reply(try handleEndEpisode(args.isEmpty ? nil : args))
    }

    public func recallEpisode(id: UUID, limit: Int?) async throws -> ToolReply {
        try prepareStorage()
        var args: [String: Value] = ["episode_id": .string(id.uuidString)]
        if let limit { args["limit"] = .int(limit) }
        return Self.reply(try handleRecallEpisode(args))
    }

    public func listEpisodes(limit: Int?) async throws -> ToolReply {
        try prepareStorage()
        return Self.reply(try handleListEpisodes(limit.map { ["limit": .int($0)] }))
    }

    public func checkpoint(title: String, sessionKey: String?) async throws -> ToolReply {
        try prepareStorage()
        _ = sessionKey
        return Self.reply(try handleCheckpoint(["title": .string(title)]))
    }

    public func resume(taskId: Int) async throws -> ToolReply {
        try prepareStorage()
        return Self.reply(try handleResume(["task_id": .int(taskId)]))
    }

    public func listTasks() async throws -> ToolReply {
        try prepareStorage()
        return Self.reply(try handleListTasks(nil))
    }

    public func findClusters(project: String?) async throws -> ToolReply {
        try prepareStorage()
        return Self.reply(try await handleFindClusters(project.map { ["project": .string($0)] }))
    }

    public func detectCommunities(project: String) async throws -> ToolReply {
        try prepareStorage()
        return Self.reply(try await handleDetectCommunities(["project": .string(project)]))
    }

    public func organize(ids: [UUID], label: String, project: String?, summary: String?) async throws -> ToolReply {
        try prepareStorage()
        var args: [String: Value] = [
            "ids": .array(ids.map { .string($0.uuidString) }),
            "label": .string(label),
        ]
        if let project { args["project"] = .string(project) }
        if let summary { args["summary"] = .string(summary) }
        return Self.reply(try await handleOrganize(args))
    }

    public func consolidate(ids: [UUID], content: String, topic: String?, project: String?, force: Bool) async throws -> ToolReply {
        try prepareStorage()
        var args: [String: Value] = [
            "ids": .array(ids.map { .string($0.uuidString) }),
            "content": .string(content),
        ]
        if let topic { args["topic"] = .string(topic) }
        if let project { args["project"] = .string(project) }
        if force { args["force"] = .bool(true) }
        return Self.reply(try await handleConsolidate(args))
    }

    public func vacuum() async throws -> ToolReply {
        try prepareStorage()
        return Self.reply(try handleVacuum())
    }

    public func trainVectors() async throws -> ToolReply {
        try prepareStorage()
        return Self.reply(try handleTrainVectors())
    }

    // MARK: Result mapping

    static func text(from result: CallTool.Result) -> String {
        result.content.compactMap { block -> String? in
            if case .text(let text, _, _) = block { return text }
            return nil
        }.joined(separator: "\n")
    }

    static func reply(_ result: CallTool.Result) -> ToolReply {
        ToolReply(text: text(from: result), isError: result.isError ?? false)
    }
}
