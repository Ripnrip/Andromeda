import Foundation

/// Fail-closed, atomic install transaction for a minimal `.app` bundle.
///
/// BIN-101 / HAB-621. Companion to `BinaryInstaller` (bare Mach-O, HAB-618).
/// `scripts/install-and-sign.sh` still copies the unsigned binary into
/// `~/Applications/*.app` *before* `codesign --force --deep`, which is the
/// same copy-before-sign window that got the CLI SIGKILLed (HAB-606). This
/// type inverts the order:
///
/// 1. validate the source executable,
/// 2. assemble a complete `.app` at a **staging** path next to the destination
///    (same volume → publish is a same-volume replace/rename, never a
///    cross-volume copy),
/// 3. strip leftover signatures on the inner binary and the staging bundle,
/// 4. ad-hoc re-sign the staging bundle (`codesign --force --deep --sign -`),
/// 5. strictly verify (`codesign --verify --deep --strict`),
/// 6. park the previous destination bundle (same-volume rename) if it
///    exists, then `moveItem` staging → destination,
/// 7. strictly verify the published dest (`codesign --verify --deep --strict`),
/// 8. strictly verify each published companion dylib at dest
///    (`codesign --verify --strict`); `--deep` on the bundle is not enough
///    to guarantee a standalone-valid nested Mach-O (HAB-673, HAB-631 leftover),
/// 9. drop the parked backup only after dest + companions succeed. A failed
///    post-publish dest or companion verify restores the parked bundle
///    (HAB-630 / HAB-673).
///
/// The live destination is never mutated until the staging bundle has a
/// strict-valid signature. Any failure before publish leaves the destination
/// untouched and removes the staging tree. After publish, a failed dest
/// verify restores the previous bundle (or leaves dest absent on a fresh
/// install) and removes staging/rollback/orphan leftovers.
///
/// After assemble, `otool -L` inspects the inner executable. Required
/// runtime-relative dylibs (`@rpath` / `@loader_path` / `@executable_path`)
/// must sit next to the source (copied into `Contents/MacOS` before
/// `--deep` sign) or the transaction fails closed (HAB-671, HAB-625 leftover).
/// Companion dylibs are themselves `otool -L`'d (HAB-675, HAB-674 leftover):
/// a nested required adjacent name is staged too, and a missing nested
/// required dylib fails closed before publish. Weak and system loads stay
/// allowed. Dest-bundle leftovers do **not** satisfy gaps — the whole `.app`
/// is replaced. After publish, each companion is verified at dest; failure
/// restores the parked bundle (HAB-673, HAB-631 leftover).
///
/// Out of scope: LaunchAgent plist rewrite/bootstrap, `open -a`, writing
/// `~/Applications` (callers choose the destination).
public actor AppBundleInstaller {
    /// Info.plist key sealing the immutable source revision into the signed `.app` bundle.
    public static let buildRevisionInfoKey = "AndromedaBuildRevision"

    /// Identity written into `Contents/Info.plist`.
    public struct Spec: Sendable {
        public var productName: String
        public var bundleIdentifier: String
        public var displayName: String
        public var shortVersion: String
        public var buildVersion: String
        public var buildRevision: String?
        public var lsuiElement: Bool
        public var minimumSystemVersion: String

        public init(
            productName: String,
            bundleIdentifier: String,
            displayName: String,
            shortVersion: String = "0.3",
            buildVersion: String,
            buildRevision: String? = nil,
            lsuiElement: Bool = false,
            minimumSystemVersion: String = "14.0"
        ) {
            self.productName = productName
            self.bundleIdentifier = bundleIdentifier
            self.displayName = displayName
            self.shortVersion = shortVersion
            self.buildVersion = buildVersion
            self.buildRevision = buildRevision
            self.lsuiElement = lsuiElement
            self.minimumSystemVersion = minimumSystemVersion
        }
    }

    /// Outcome of a successful bundle install.
    public struct Report: Sendable, CustomStringConvertible {
        public let source: String
        public let destination: String
        public let bundleIdentifier: String
        public let productName: String
        public let bytes: Int
        public let replacedExisting: Bool
        /// Adjacent required dylibs copied into `Contents/MacOS` (HAB-671).
        public let companionDylibs: [String]

        public var description: String {
            """
            install-app report
              source:       \(source)
              destination:  \(destination)
              bundle id:    \(bundleIdentifier)
              product:      \(productName)
              replaced:     \(replacedExisting)
              companions:   \(companionDylibs.joined(separator: ", "))
              size:         \(bytes) bytes
            """
        }
    }

    public enum InstallError: Error, CustomStringConvertible, Sendable {
        case sourceMissing(String)
        case sourceNotExecutable(String)
        case productNameUnsafe(String)
        case invalidBuildRevision(String)
        case destinationNotBundle(String)
        case destinationIsFile(String)
        case stagingFailed(String)
        case plistFailed(String)
        case chmodFailed(String)
        case signingFailed(String)
        case verificationFailed(String)
        case publishFailed(String)
        case postPublishVerificationFailed(String)
        case linkedLibraryInspectionFailed(String)
        case missingRequiredLinkedLibrary(String)
        case rpathUnsupported(detail: String, rpath: String)

        public var description: String {
            switch self {
            case let .sourceMissing(path):
                "Source executable not found: \(path)"
            case let .sourceNotExecutable(path):
                "Source is not an executable file: \(path)"
            case let .productNameUnsafe(name):
                "Product name must be a single safe filename (no /, no . or .. "
                    + "component, no NUL, not empty), not a path: \(name)"
            case let .invalidBuildRevision(revision):
                "Build revision must be 40 or 64 lowercase hexadecimal characters: \(revision)"
            case let .destinationNotBundle(path):
                "Destination must be an .app bundle path: \(path)"
            case let .destinationIsFile(path):
                "Destination exists and is a file, not a bundle: \(path)"
            case let .stagingFailed(detail):
                "Failed to stage .app bundle: \(detail)"
            case let .plistFailed(detail):
                "Failed to write Info.plist: \(detail)"
            case let .chmodFailed(detail):
                "Failed to make inner executable executable: \(detail)"
            case let .signingFailed(detail):
                "Ad-hoc deep-sign of staged bundle failed (destination untouched): \(detail)"
            case let .verificationFailed(detail):
                "Strict deep verification of staged bundle failed (destination untouched): \(detail)"
            case let .publishFailed(detail):
                "Atomic publish into destination failed (destination untouched): \(detail)"
            case let .postPublishVerificationFailed(detail):
                "Published bundle or companion failed post-publish verification (destination restored): \(detail)"
            case let .linkedLibraryInspectionFailed(detail):
                "Could not inspect linked libraries of staged inner executable (destination untouched): \(detail)"
            case let .missingRequiredLinkedLibrary(detail):
                "Staged bundle is missing a required non-system dylib (destination untouched): \(detail)"
            case let .rpathUnsupported(detail, rpath):
                "Required @rpath load cannot be reproduced by this install layout "
                    + "(adjacent-name flattening would silently change where dyld finds it): "
                    + "\(detail) — rpath: \(rpath)"
            }
        }
    }

    private let shell: any ShellExecuting
    private let fileManager: FileManager

    public init(
        shell: (any ShellExecuting)? = LiveShell(),
        fileManager: FileManager = .default
    ) {
        self.shell = shell ?? LiveShell()
        self.fileManager = fileManager
    }

    /// A product name is a **single filename**, not a path: it names
    /// `Contents/MacOS/<productName>` inside the staging bundle. A name like
    /// `../../../escaped` would resolve outside `Contents/MacOS` during
    /// assemble (`copyItem` follows the `..` components), planting the
    /// executable outside the bundle that `codesign --deep` then seals.
    /// Fail closed on anything that is not one safe path component.
    public static func isSafeProductName(_ name: String) -> Bool {
        // Not empty, no path separators, no current/parent components, no NUL.
        !name.isEmpty
            && !name.contains("/")
            && !name.contains("\0")
            && name != "."
            && name != ".."
    }

    /// Validates an immutable lowercase hexadecimal build revision (40- or 64-char SHA).
    public static func isValidBuildRevision(_ revision: String) -> Bool {
        let count = revision.utf8.count
        return (count == 40 || count == 64)
            && revision.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// Assemble, sign, verify, and atomically publish a `.app` bundle.
    public func install(source: URL, destination: URL, spec: Spec) async throws -> Report {
        guard Self.isSafeProductName(spec.productName) else {
            throw InstallError.productNameUnsafe(spec.productName)
        }
        if let buildRevision = spec.buildRevision, !Self.isValidBuildRevision(buildRevision) {
            throw InstallError.invalidBuildRevision(buildRevision)
        }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: source.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw InstallError.sourceMissing(source.path)
        }
        guard fileManager.isExecutableFile(atPath: source.path) else {
            throw InstallError.sourceNotExecutable(source.path)
        }
        guard destination.pathExtension == "app" else {
            throw InstallError.destinationNotBundle(destination.path)
        }
        if fileManager.fileExists(atPath: destination.path, isDirectory: &isDirectory) {
            if !isDirectory.boolValue {
                throw InstallError.destinationIsFile(destination.path)
            }
        }

        let destinationDirectory = destination.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        } catch {
            throw InstallError.stagingFailed("could not create \(destinationDirectory.path): \(error.localizedDescription)")
        }

        // `.app` suffix so codesign treats the staging tree as a bundle.
        let stagingURL = destinationDirectory
            .appendingPathComponent(".\(spec.productName).install-\(UUID().uuidString).tmp.app")

        func cleanupAndThrow(_ error: InstallError) -> InstallError {
            try? fileManager.removeItem(at: stagingURL)
            return error
        }

        do {
            try assembleBundle(at: stagingURL, source: source, spec: spec)
        } catch let error as InstallError {
            throw cleanupAndThrow(error)
        } catch {
            throw cleanupAndThrow(.stagingFailed(error.localizedDescription))
        }

        let innerBinary = stagingURL
            .appendingPathComponent("Contents/MacOS/\(spec.productName)")
        let macosDir = innerBinary.deletingLastPathComponent()
        let sourceDirectory = source.deletingLastPathComponent()

        // HAB-675: inspect companions too — nested required adjacent names
        // join the same fail-closed + stage set (BinaryInstaller HAB-674).
        // PR #88: images with @rpath loads must declare adjacent rpaths only.
        // Normalize Xcode 27.2 `/usr/lib/swift` system Swift `@rpath` loads on
        // the staged inner binary to direct `/usr/lib/swift/<name>` loads first.
        let sourceAdjacentNames = Set(
            (try? fileManager.contentsOfDirectory(atPath: sourceDirectory.path)) ?? []
        )
        let libraries: [BinaryInstaller.LinkedLibrary]
        do {
            let initial: [BinaryInstaller.LinkedLibrary]
            do {
                initial = try await BinaryInstaller.normalizeSystemSwiftRuntimeLoads(
                    at: innerBinary,
                    sourceDirectory: sourceDirectory,
                    shell: shell,
                    fileExists: { path in
                        sourceAdjacentNames.contains(URL(fileURLWithPath: path).lastPathComponent)
                    }
                )
            } catch let error as BinaryInstaller.InstallError {
                throw mapRpathError(error)
            }
            libraries = try await expandLinkedLibraries(
                initial: initial,
                sourceDirectory: sourceDirectory,
                innerBinary: innerBinary
            )
        } catch let error as InstallError {
            throw cleanupAndThrow(error)
        } catch {
            throw cleanupAndThrow(.linkedLibraryInspectionFailed(error.localizedDescription))
        }

        let gaps = BinaryInstaller.requiredLibraryGaps(
            libraries,
            adjacentDirectory: macosDir,
            sourceDirectory: sourceDirectory,
            fileExists: { [fileManager] path in
                fileManager.fileExists(atPath: path)
            }
        )
        if !gaps.isEmpty {
            let detail = gaps.map(\.installName).joined(separator: ", ")
            throw cleanupAndThrow(.missingRequiredLinkedLibrary(detail))
        }

        let companionNames: [String]
        do {
            companionNames = try stageCompanionDylibs(
                libraries: libraries,
                sourceDirectory: sourceDirectory,
                macosDirectory: macosDir
            )
        } catch let error as InstallError {
            throw cleanupAndThrow(error)
        } catch {
            throw cleanupAndThrow(.stagingFailed(error.localizedDescription))
        }

        // Best-effort strip of any signature that came along with the source
        // copy (Apple-signed system binaries, linker-signed SwiftPM artifacts).
        // Failures are ignored — the subsequent --force --deep re-sign is the
        // source of truth, matching install-and-sign.sh.
        _ = try? await shell.execute(["codesign", "--remove-signature", innerBinary.path])
        _ = try? await shell.execute(["codesign", "--remove-signature", stagingURL.path])

        let signResult = try await shell.execute([
            "codesign", "--force", "--deep", "--sign", "-", stagingURL.path,
        ])
        guard signResult.success else {
            throw cleanupAndThrow(.signingFailed(signResult.output))
        }

        let verifyResult = try await shell.execute([
            "codesign", "--verify", "--deep", "--strict", stagingURL.path,
        ])
        guard verifyResult.success else {
            throw cleanupAndThrow(.verificationFailed(verifyResult.output))
        }

        let replacedExisting = fileManager.fileExists(atPath: destination.path)

        // Park the previous dest bundle so a failed publish or post-publish
        // verify can restore it (HAB-630). Same-volume rename, matching
        // BinaryInstaller HAB-629.
        let backupURL: URL?
        if replacedExisting {
            let parked = destinationDirectory
                .appendingPathComponent(".\(spec.productName).rollback-\(UUID().uuidString).tmp.app")
            do {
                try fileManager.moveItem(at: destination, to: parked)
                backupURL = parked
            } catch {
                throw cleanupAndThrow(
                    .publishFailed("park(\(destination.path) -> \(parked.path)): \(error.localizedDescription)")
                )
            }
        } else {
            backupURL = nil
        }

        func rollbackPublish() {
            if fileManager.fileExists(atPath: destination.path) {
                let orphan = destinationDirectory
                    .appendingPathComponent(".\(spec.productName).orphan-\(UUID().uuidString).tmp.app")
                do {
                    try fileManager.moveItem(at: destination, to: orphan)
                    try? fileManager.removeItem(at: orphan)
                } catch {
                    try? fileManager.removeItem(at: destination)
                }
            }
            if let backupURL, fileManager.fileExists(atPath: backupURL.path) {
                try? fileManager.moveItem(at: backupURL, to: destination)
            }
            try? fileManager.removeItem(at: stagingURL)
        }

        do {
            try fileManager.moveItem(at: stagingURL, to: destination)
        } catch {
            rollbackPublish()
            throw InstallError.publishFailed(error.localizedDescription)
        }

        let bytes = directoryByteSize(at: destination)

        let postVerify = try await shell.execute([
            "codesign", "--verify", "--deep", "--strict", destination.path,
        ])
        guard postVerify.success else {
            rollbackPublish()
            throw InstallError.postPublishVerificationFailed(postVerify.output)
        }
        // HAB-673: dest --deep --strict is not enough — a nested companion
        // can fail standalone `codesign --verify --strict` even when the
        // bundle's sealed resources look fine. Restore parked dest.
        for name in companionNames {
            let companionURL = destination
                .appendingPathComponent("Contents/MacOS")
                .appendingPathComponent(name)
            let companionVerify = try await shell.execute([
                "codesign", "--verify", "--strict", companionURL.path,
            ])
            guard companionVerify.success else {
                rollbackPublish()
                throw InstallError.postPublishVerificationFailed(
                    "\(name): \(companionVerify.output)"
                )
            }
        }
        if let backupURL {
            try? fileManager.removeItem(at: backupURL)
        }

        return Report(
            source: source.path,
            destination: destination.path,
            bundleIdentifier: spec.bundleIdentifier,
            productName: spec.productName,
            bytes: bytes,
            replacedExisting: replacedExisting,
            companionDylibs: companionNames
        )
    }

    private func assembleBundle(at stagingURL: URL, source: URL, spec: Spec) throws {
        let macos = stagingURL.appendingPathComponent("Contents/MacOS")
        let resources = stagingURL.appendingPathComponent("Contents/Resources")
        try fileManager.createDirectory(at: macos, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)

        let inner = macos.appendingPathComponent(spec.productName)
        try fileManager.copyItem(at: source, to: inner)
        do {
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: inner.path)
        } catch {
            throw InstallError.chmodFailed(error.localizedDescription)
        }

        var info: [String: Any] = [
            "CFBundleDisplayName": spec.displayName,
            "CFBundleExecutable": spec.productName,
            "CFBundleIdentifier": spec.bundleIdentifier,
            "CFBundleName": spec.displayName,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": spec.shortVersion,
            "CFBundleVersion": spec.buildVersion,
            "LSMinimumSystemVersion": spec.minimumSystemVersion,
            "LSUIElement": spec.lsuiElement,
            "NSHighResolutionCapable": true,
            "NSPrincipalClass": "NSApplication",
        ]
        if let buildRevision = spec.buildRevision {
            info[Self.buildRevisionInfoKey] = buildRevision
        }
        do {
            let data = try PropertyListSerialization.data(
                fromPropertyList: info,
                format: .xml,
                options: 0
            )
            try data.write(
                to: stagingURL.appendingPathComponent("Contents/Info.plist"),
                options: .atomic
            )
        } catch {
            throw InstallError.plistFailed(error.localizedDescription)
        }
    }

    private func loadLinkedLibraries(at staged: URL) async throws -> [BinaryInstaller.LinkedLibrary] {
        let result = try await shell.execute(["/usr/bin/otool", "-L", staged.path])
        guard result.success else {
            throw InstallError.linkedLibraryInspectionFailed(result.output)
        }
        return BinaryInstaller.parseOtoolL(result.output)
    }

    /// Walk source-adjacent companions and union their load commands.
    ///
    /// HAB-671 only inspected the inner executable. A dylib that itself
    /// requires `@loader_path/libnested.dylib` would then publish without
    /// the nested file (or succeed when the nested file is missing). BFS
    /// over adjacent names, skipping missing source files. Dest-bundle
    /// leftovers still do not satisfy gaps (whole `.app` is replaced).
    private func expandLinkedLibraries(
        initial: [BinaryInstaller.LinkedLibrary],
        sourceDirectory: URL,
        innerBinary: URL
    ) async throws -> [BinaryInstaller.LinkedLibrary] {
        var all = initial
        var seen: Set<String> = []
        var queue: [String] = []
        func enqueue(_ libraries: [BinaryInstaller.LinkedLibrary]) {
            for library in libraries {
                if library.isWeak {
                    continue
                }
                guard let name = library.adjacentFileName else { continue }
                if seen.insert(name).inserted {
                    queue.append(name)
                }
            }
        }
        enqueue(initial)
        // The inner executable must satisfy the adjacent-rpath law (PR #88).
        do {
            try await BinaryInstaller.validateAdjacentRpaths(
                of: initial,
                at: innerBinary,
                fileName: innerBinary.lastPathComponent,
                shell: shell
            )
        } catch let error as BinaryInstaller.InstallError {
            throw mapRpathError(error)
        }
        var index = 0
        while index < queue.count {
            let name = queue[index]
            index += 1
            let sourceURL = sourceDirectory.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: sourceURL.path) else { continue }
            let nested = try await loadLinkedLibraries(at: sourceURL)
            // Every source-adjacent image joining the set: same law (PR #88).
            do {
                try await BinaryInstaller.validateAdjacentRpaths(
                    of: nested,
                    at: sourceURL,
                    fileName: name,
                    shell: shell
                )
            } catch let error as BinaryInstaller.InstallError {
                throw mapRpathError(error)
            }
            all.append(contentsOf: nested)
            enqueue(nested)
        }
        return all
    }

    /// The shared adjacent-rpath law lives in `BinaryInstaller`; translate
    /// its typed error into this installer's own vocabulary.
    private func mapRpathError(_ error: BinaryInstaller.InstallError) -> InstallError {
        if case let .rpathUnsupported(detail, rpath) = error {
            return .rpathUnsupported(detail: detail, rpath: rpath)
        }
        if case let .companionRewriteFailed(detail) = error {
            return .stagingFailed(detail)
        }
        if case let .linkedLibraryInspectionFailed(detail) = error {
            return .linkedLibraryInspectionFailed(detail)
        }
        return .linkedLibraryInspectionFailed(error.localizedDescription)
    }

    /// Copy source-adjacent required dylibs into `Contents/MacOS` so
    /// `@loader_path` / `@executable_path` / flat `@rpath` resolve after publish.
    private func stageCompanionDylibs(
        libraries: [BinaryInstaller.LinkedLibrary],
        sourceDirectory: URL,
        macosDirectory: URL
    ) throws -> [String] {
        var names: [String] = []
        var seen: Set<String> = []
        for library in libraries {
            if library.isWeak {
                continue
            }
            guard let name = library.adjacentFileName else { continue }
            guard seen.insert(name).inserted else { continue }
            let sourceURL = sourceDirectory.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: sourceURL.path) else { continue }
            let destURL = macosDirectory.appendingPathComponent(name)
            if fileManager.fileExists(atPath: destURL.path) {
                continue
            }
            do {
                try fileManager.copyItem(at: sourceURL, to: destURL)
            } catch {
                throw InstallError.stagingFailed("\(name): \(error.localizedDescription)")
            }
            do {
                try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destURL.path)
            } catch {
                throw InstallError.chmodFailed("\(name): \(error.localizedDescription)")
            }
            names.append(name)
        }
        return names.sorted()
    }

    private func directoryByteSize(at url: URL) -> Int {
        let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )
        var total = 0
        while let item = enumerator?.nextObject() as? URL {
            let values = try? item.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true {
                total += values?.fileSize ?? 0
            }
        }
        return total
    }
}
