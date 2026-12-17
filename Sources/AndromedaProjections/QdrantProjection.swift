import AndromedaDomain
import AndromedaMemory
import Foundation

/// Finite failures never embed URLs, paths, content, or remote diagnostic bodies.
public enum QdrantProjectionError: Error, Sendable, Equatable {
    case invalidURL, encodingFailed, transportFailure, rejectedResponse
    case responseTooLarge, invalidVector, payloadTooLarge
}

/// Rebuildable vector projection. Direct callers get the same local-only floor as
/// routed callers: private/internal, cloak and credential-bearing records never egress.
public actor QdrantProjection: MemoryProjectionSink {
    public nonisolated let sinkID = "memory.projection.qdrant"
    public nonisolated let schemaVersion = "memory.projection.qdrant.v1"
    public typealias Transport = @Sendable (URLRequest) async throws -> Void
    private let baseURL: URL
    private let embeddingProvider: any EmbeddingProvider
    private let transport: Transport

    private struct Collection: Encodable {
        struct Vectors: Encodable { let size: Int; let distance: String }
        let vectors: Vectors
    }
    private struct Upsert: Encodable {
        struct Payload: Encodable {
            let memory_id: String
            let kind: MemoryKind
            let privacy: PrivacyLevel
            let summary: String
            let content: String
            let tags: [String]
            let checksum: String
            let created_at: String
        }
        struct Point: Encodable { let id: String; let vector: [Float]; let payload: Payload }
        let points: [Point]
    }

    /// An injected transport can fail-if-called without constructing network fixtures.
    public init(
        baseURL: URL, embeddingProvider: any EmbeddingProvider,
        urlSession: URLSession = .shared, transport: Transport? = nil
    ) {
        self.baseURL = baseURL
        self.embeddingProvider = embeddingProvider
        self.transport = transport ?? { request in
            do {
                let (bytes, response) = try await urlSession.bytes(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode) ||
                        (http.statusCode == 409 && request.url?.path.hasSuffix("/points") == false) else {
                    throw QdrantProjectionError.rejectedResponse
                }
                // Response content is not used. Bound small acknowledgement bodies;
                // this is not per-byte bulk pipe ingestion or a retained response dump.
                var count = 0
                for try await _ in bytes {
                    try Task.checkCancellation()
                    count += 1
                    guard count <= 65_536 else { throw QdrantProjectionError.responseTooLarge }
                }
            } catch is CancellationError { throw CancellationError() }
            catch let error as QdrantProjectionError { throw error }
            catch {
                try Task.checkCancellation()
                throw QdrantProjectionError.transportFailure
            }
        }
    }

    /// Pure policy floor, independently invoked again by direct write.
    public nonisolated func accepts(_ record: MemoryRecord) -> Bool {
        MemoryPrivacyPolicy.isExportable(record)
    }

    /// Applies policy before embedding, transport, or collection creation. Stable memory
    /// IDs make upsert replay idempotent at this endpoint, not globally exactly once.
    public func write(record: MemoryRecord) async throws -> MemoryWriteReceipt {
        try Task.checkCancellation()
        guard accepts(record), let projectID = record.scope.projectID else {
            return receipt(record, status: .skipped, verification: .unsupported)
        }
        guard record.content.utf8.count <= 256 * 1_024,
              record.summary.utf8.count <= 16 * 1_024, record.tags.count <= 256,
              record.tags.allSatisfy({ $0.utf8.count <= 1_024 }) else {
            throw QdrantProjectionError.payloadTooLarge
        }
        let dimension = embeddingProvider.dimension
        guard (1...16_384).contains(dimension) else { throw QdrantProjectionError.invalidVector }
        let vector = embeddingProvider.embedding(for: record.content)
        guard vector.count == dimension, vector.allSatisfy(\.isFinite) else {
            throw QdrantProjectionError.invalidVector
        }
        let collection = "andromeda-memories-\(projectID.description)"
        let create = try makeRequest(
            path: "/collections/\(collection)",
            body: Collection(vectors: .init(size: dimension, distance: "Cosine"))
        )
        try await send(create)
        try Task.checkCancellation()
        let payload = Upsert.Payload(
            memory_id: record.memoryID.description, kind: record.kind, privacy: record.privacyLevel,
            summary: record.summary, content: record.content, tags: record.tags,
            checksum: record.checksum, created_at: ISO8601DateFormatter().string(from: record.createdAt)
        )
        let upsert = try makeRequest(
            path: "/collections/\(collection)/points",
            body: Upsert(points: [.init(id: record.memoryID.description, vector: vector, payload: payload)])
        )
        try await send(upsert)
        return receipt(record, status: .committed, verification: .pending)
    }

    /// Encodes the unchanged v1 wire fields using typed DTOs and bounds request bytes.
    private func makeRequest<Body: Encodable>(path: String, body: Body) throws -> URLRequest {
        guard ["https", "http"].contains(baseURL.scheme?.lowercased() ?? ""),
              baseURL.user == nil, baseURL.password == nil,
              let url = URL(string: path, relativeTo: baseURL)?.absoluteURL else {
            throw QdrantProjectionError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do { request.httpBody = try JSONEncoder().encode(body) }
        catch { throw QdrantProjectionError.encodingFailed }
        guard (request.httpBody?.count ?? 0) <= 1_024 * 1_024 else {
            throw QdrantProjectionError.payloadTooLarge
        }
        return request
    }

    /// Owns and joins the cooperative HTTP task under a finite total deadline.
    private func send(_ request: URLRequest) async throws {
        let transport = self.transport
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await transport(request) }
                group.addTask {
                    try await Task.sleep(for: .seconds(30))
                    throw QdrantProjectionError.transportFailure
                }
                defer { group.cancelAll() }
                _ = try await group.next()
            }
        } catch is CancellationError { throw CancellationError() }
        catch let error as QdrantProjectionError { throw error }
        catch {
            try Task.checkCancellation()
            throw QdrantProjectionError.transportFailure
        }
    }

    /// Creates stable receipts without copying transport diagnostics into them.
    private func receipt(
        _ record: MemoryRecord, status: MemoryWriteStatus, verification: VerificationStatus
    ) -> MemoryWriteReceipt {
        .init(memoryID: record.memoryID, sinkID: sinkID, schemaVersion: schemaVersion,
              checksum: record.checksum, status: status, verification: verification)
    }
}
