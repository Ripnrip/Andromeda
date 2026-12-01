import AndromedaDomain
import AndromedaHTTP
import AndromedaMemory
import AndromedaProjections
import Foundation
import Logging

/// Reads a curated control-plane snapshot from the existing runtime owners.
public struct ControlPlaneRuntimeState: ControlPlaneStateSourcing {
    private let configuration: AndromedaRuntimeConfiguration
    private let memoryRuntime: MemoryRuntime
    private let projectionRuntime: ProjectionRuntime

    /// Injects existing runtime objects without creating another store or reading credentials.
    public init(
        configuration: AndromedaRuntimeConfiguration,
        memoryRuntime: MemoryRuntime,
        projectionRuntime: ProjectionRuntime,
        logger: Logger = Logger(label: "andromeda.control-plane.state")
    ) {
        self.configuration = configuration
        self.memoryRuntime = memoryRuntime
        self.projectionRuntime = projectionRuntime
    }

    /// Reads counts only; failures become finite codes before the HTTP route can log them.
    public func snapshot() async throws -> ControlPlaneSnapshot {
        let memoryCount: Int
        let pending: Int
        do {
            try Task.checkCancellation()
            memoryCount = try await memoryRuntime.operationalRecordCount()
            pending = try await projectionRuntime.pendingCount()
        } catch {
            throw MemoryCapabilityFailure.classify(error)
        }
        var surfaces = ["http"]
        if configuration.mcp != nil { surfaces.append("mcp") }
        if ControlPlaneRoute.isEnabled(), configuration.mcp?.bearerToken.isEmpty == false {
            surfaces.append("control")
        }
        return ControlPlaneSnapshot(
            service: configuration.serviceName,
            version: configuration.version,
            surfaces: surfaces,
            counts: .init(memories: memoryCount, projectionBacklog: pending),
            capturedAt: Date().timeIntervalSince1970
        )
    }
}

/// Dispatches control actions through the same projection owner as the periodic runtime loop.
public struct ControlPlaneRuntimeActions: ControlActionDispatching {
    private let projectionRuntime: ProjectionRuntime
    private let logger: Logger

    /// Uses the existing projection owner; no direct backend fanout occurs at this adapter.
    public init(
        projectionRuntime: ProjectionRuntime,
        logger: Logger = Logger(label: "andromeda.control-plane.actions")
    ) {
        self.projectionRuntime = projectionRuntime
        self.logger = logger
    }

    /// Returns bounded counts or finite errors, never raw queue/provider failure strings.
    public func dispatch(_ action: ControlAction) async -> ControlActionOutcome {
        switch action {
        case .drainProjections:
            do {
                try Task.checkCancellation()
                let pass = try await projectionRuntime.retryPendingPass()
                let outcomes = pass.outcomes
                let recovered = outcomes.filter { $0.disposition == .committed }.count
                let summary = pass.summary
                let blocked = outcomes.filter { if case .blocked = $0.disposition { return true }; return false }.count
                let retained = summary.retained
                let attempted = summary.attempted
                logger.info(
                    "Control projection retry pass completed",
                    metadata: [
                        "attempted": .stringConvertible(attempted),
                        "recovered": .stringConvertible(recovered),
                        "blocked": .stringConvertible(blocked),
                        "retained": .stringConvertible(retained),
                        "state": .string(summary.state.rawValue),
                    ]
                )
                return ControlActionOutcome(
                    action: action.rawValue,
                    status: retained == 0 && summary.state == .completed ? .ok : .error,
                    detail: "attempted \(attempted), recovered \(recovered), blocked \(blocked), retained \(retained)"
                )
            } catch {
                let failure = MemoryCapabilityFailure.classify(error)
                logger.error("Control projection drain failed", metadata: ["code": .string(failure.rawValue)])
                return ControlActionOutcome(action: action.rawValue, status: .error, detail: failure.rawValue)
            }
        }
    }
}
