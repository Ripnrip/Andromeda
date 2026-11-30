#!/usr/bin/env swift
import Foundation

/// Finite, enumerable skill sources; callers cannot select an arbitrary filesystem path.
enum LessonSkill: String, CaseIterable {
  case canon = "swift-canon"
  case reviewGate = "swift-review-gate"
  case projectOverlay = "swift-skill"

  /// Only existing API-served skills need deployment-local archive copies.
  var isAPIServed: Bool {
    switch self {
    case .canon, .reviewGate: true
    case .projectOverlay: false
    }
  }
}

/// A validated ZIP member, kept in deterministic name order before encoding.
struct ArchiveMember {
  let name: String
  let bytes: Data
}

/// Explicit build failures are observable and leave already-published files untouched.
enum BundleError: Error {
  case invalidArguments
  case invalidMember(String)
  case oversizedMember(String)
  case missingSkill(String)
}

/// Encodes a little-endian ZIP field without alignment assumptions or host-endian dependence.
func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
  var littleEndian = value.littleEndian
  withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
}

/// Computes the ZIP CRC-32 polynomial over bounded source bytes.
func crc32(_ bytes: Data) -> UInt32 {
  var result = UInt32.max
  for byte in bytes {
    result ^= UInt32(byte)
    for _ in 0..<8 {
      result = (result >> 1) ^ ((result & 1) == 1 ? 0xEDB8_8320 : 0)
    }
  }
  return ~result
}

/// Writes portable ZIP32 stored entries with fixed timestamps, modes and ordering.
/// No subprocess, current time, machine path, environment value or metadata enters the archive.
func zip(_ members: [ArchiveMember]) throws -> Data {
  var local = Data()
  var central = Data()
  for member in members.sorted(by: { $0.name < $1.name }) {
    let name = Data(member.name.utf8)
    guard name.count <= Int(UInt16.max), !member.name.hasPrefix("/"),
      !member.name.split(separator: "/").contains("..")
    else {
      throw BundleError.invalidMember(member.name)
    }
    guard member.bytes.count <= 4 * 1024 * 1024 else {
      throw BundleError.oversizedMember(member.name)
    }
    let offset = UInt32(local.count)
    let size = UInt32(member.bytes.count)
    let checksum = crc32(member.bytes)
    append(UInt32(0x0403_4B50), to: &local)
    append(UInt16(20), to: &local)
    append(UInt16(0x0800), to: &local)  // UTF-8 names
    append(UInt16(0), to: &local)  // Stored, not runtime-compressed
    append(UInt16(0), to: &local)
    append(UInt16(0x0021), to: &local)  // 1980-01-01
    append(checksum, to: &local)
    append(size, to: &local)
    append(size, to: &local)
    append(UInt16(name.count), to: &local)
    append(UInt16(0), to: &local)
    local.append(name)
    local.append(member.bytes)

    append(UInt32(0x0201_4B50), to: &central)
    append(UInt16(0x0314), to: &central)  // Unix ZIP v2.0
    append(UInt16(20), to: &central)
    append(UInt16(0x0800), to: &central)
    append(UInt16(0), to: &central)
    append(UInt16(0), to: &central)
    append(UInt16(0x0021), to: &central)
    append(checksum, to: &central)
    append(size, to: &central)
    append(size, to: &central)
    append(UInt16(name.count), to: &central)
    append(UInt16(0), to: &central)
    append(UInt16(0), to: &central)
    append(UInt16(0), to: &central)
    append(UInt16(0), to: &central)
    append(UInt32(0x81A4_0000), to: &central)  // Regular file, mode 0644
    append(offset, to: &central)
    central.append(name)
  }
  let centralOffset = UInt32(local.count)
  local.append(central)
  append(UInt32(0x0605_4B50), to: &local)
  append(UInt16(0), to: &local)
  append(UInt16(0), to: &local)
  append(UInt16(members.count), to: &local)
  append(UInt16(members.count), to: &local)
  append(UInt32(central.count), to: &local)
  append(centralOffset, to: &local)
  append(UInt16(0), to: &local)
  return local
}

/// Projects operator-local checkout/proof examples into explicit public placeholders.
/// This export transformation preserves the complete member set and canonical source files.
func publicProjection(_ bytes: Data) throws -> Data {
  var text = String(decoding: bytes, as: UTF8.self)
  let rules = [
    (#"~/Developer/([A-Za-z0-9._-]+)"#, "<local-checkout>/$1"),
    (#"~/[A-Za-z0-9._-]+/[A-Za-z0-9._/-]*proof[A-Za-z0-9._/-]*"#, "<local-proof-output>/"),
  ]
  for (pattern, replacement) in rules {
    let expression = try NSRegularExpression(pattern: pattern)
    text = expression.stringByReplacingMatches(
      in: text, range: NSRange(text.startIndex..., in: text), withTemplate: replacement)
  }
  return Data(text.utf8)
}

/// Collects every regular Markdown source and applies the documented public-safe export.
func members(root: URL, skill: LessonSkill) throws -> [ArchiveMember] {
  let relativeRoot = ".claude/skills/\(skill.rawValue)"
  let source = root.appendingPathComponent(relativeRoot)
  guard
    let files = FileManager.default.enumerator(
      at: source, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
      options: [.skipsHiddenFiles]
    )
  else { throw BundleError.missingSkill(skill.rawValue) }
  var result: [ArchiveMember] = []
  for case let file as URL in files {
    let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard values.isRegularFile == true, values.isSymbolicLink != true,
      file.pathExtension == "md"
    else { continue }
    let relative = String(file.path.dropFirst(source.path.count + 1))
    result.append(
      ArchiveMember(
        name: "\(relativeRoot)/\(relative)", bytes: try publicProjection(Data(contentsOf: file))))
  }
  guard result.contains(where: { $0.name == "\(relativeRoot)/SKILL.md" }) else {
    throw BundleError.missingSkill(skill.rawValue)
  }
  return result
}

/// Rebuilds the complete public lesson bundles from current canonical, already-public sources.
func build(root: URL) throws {
  let pack = root.appendingPathComponent("web/public/lessons/pack")
  let deployment = root.appendingPathComponent("web/app/api/lessons/download/bundles")
  try FileManager.default.createDirectory(at: deployment, withIntermediateDirectories: true)
  for skill in LessonSkill.allCases {
    let archive = try zip(members(root: root, skill: skill))
    let directories = skill.isAPIServed ? [pack, deployment] : [pack]
    for directory in directories {
      try archive.write(
        to: directory.appendingPathComponent("\(skill.rawValue).zip"), options: .atomic)
    }
    let primary = try publicProjection(
      Data(contentsOf: root.appendingPathComponent(".claude/skills/\(skill.rawValue)/SKILL.md")))
    try primary.write(to: pack.appendingPathComponent("\(skill.rawValue).md"), options: .atomic)
    print("Built \(skill.rawValue).zip (\(archive.count) bytes; public Markdown synchronized).")
  }
  let template = try Data(
    contentsOf: root.appendingPathComponent(".github/PULL_REQUEST_TEMPLATE.md"))
  for directory in [pack, deployment] {
    try template.write(
      to: directory.appendingPathComponent("PULL_REQUEST_TEMPLATE.md"), options: .atomic)
  }
  let control = try Data(contentsOf: pack.appendingPathComponent("app-control.md"))
  try control.write(to: deployment.appendingPathComponent("app-control.md"), options: .atomic)
  let antiPatterns = try publicProjection(
    Data(
      contentsOf: root.appendingPathComponent(
        ".claude/skills/swift-canon/references/anti-patterns.md")))
  try antiPatterns.write(to: pack.appendingPathComponent("anti-patterns.md"), options: .atomic)

  let bestPractices = try publicProjection(
    Data(contentsOf: root.appendingPathComponent(
      ".claude/skills/swift-canon/references/best-practices.md")))
  try bestPractices.write(to: pack.appendingPathComponent("best-practices.md"), options: .atomic)

  var complete: [ArchiveMember] = []
  for skill in LessonSkill.allCases {
    complete.append(contentsOf: try members(root: root, skill: skill))
  }
  complete.append(ArchiveMember(name: ".github/PULL_REQUEST_TEMPLATE.md", bytes: template))
  for name in ["README.md", "best-practices.md", "app-control.md", "swift-ui-design-resource.md", "sequence-diagram.mmd"] {
    complete.append(ArchiveMember(
      name: name, bytes: try publicProjection(Data(contentsOf: pack.appendingPathComponent(name)))))
  }
  complete.append(ArchiveMember(
    name: "RESOURCE-RELEASE.md",
    bytes: Data("# Swift engineering resources\n\nUpdated: 2026-11-30\n\nThis is a documentation release, not a runtime-readiness or toolchain-upgrade claim. Historical evidence dates remain unchanged.\n".utf8)))
  let kit = try zip(complete)
  try kit.write(to: pack.appendingPathComponent("swift-engineering-kit-2026-11-30.zip"), options: .atomic)
  print("Built complete Swift engineering kit (\(complete.count) members; \(kit.count) bytes).")
}

do {
  guard CommandLine.arguments.count <= 2 else { throw BundleError.invalidArguments }
  let root = URL(
    fileURLWithPath: CommandLine.arguments.dropFirst().first
      ?? FileManager.default.currentDirectoryPath)
  try build(root: root)
} catch {
  FileHandle.standardError.write(Data("Lesson bundle build failed: \(error)\n".utf8))
  exit(EXIT_FAILURE)
}
