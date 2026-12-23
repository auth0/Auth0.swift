import Testing
import Foundation

/// Agent skills (`skills/<feature>/SKILL.md`).
///
/// A release records the SDK version in every skill through `.shiprc`. That only bumps the files it
/// lists, and only when the stamp equals the last release. A skill that is unlisted or stamped with
/// another version would keep a stale version without any error, so these tests fail instead.
@Suite("Agent skills")
struct SkillsTests {
    private static let shiprcPattern = "library_version: {MAJOR}.{MINOR}.{PATCH}"

    // Auth0Tests/SkillsTests.swift -> Auth0Tests -> repository root.
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    static let skills: [String] = {
        let urls = (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("skills"),
                                                                 includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return urls
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .map { $0.lastPathComponent }
            .sorted()
    }()

    private static func read(_ path: String) throws -> String {
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    // `Auth0/Version.swift` holds the last release ("3.3.1", or "4.0.0-beta.7"). The .shiprc pattern only
    // writes MAJOR.MINOR.PATCH, so compare without the prerelease.
    private static func release() throws -> String {
        let source = try read("Auth0/Version.swift")
        let line = try #require(source.components(separatedBy: "\n").first { $0.hasPrefix("let version = \"") })
        let version = try #require(line.components(separatedBy: "\"").dropFirst().first)
        return String(version.split(separator: "-").first ?? "")
    }

    private static func frontmatter(of skill: String) throws -> [String] {
        let lines = try read("skills/\(skill)/SKILL.md").components(separatedBy: "\n")
        let body = lines.dropFirst()
        guard lines.first == "---", body.contains("---") else { return [] }
        return Array(body.prefix { $0 != "---" })
    }

    private static func field(_ prefix: String, in frontmatter: [String]) -> String? {
        return frontmatter.first { $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces) }
    }

    @Test func thereIsAtLeastOneSkill() {
        #expect(!Self.skills.isEmpty)
    }

    @Test(arguments: SkillsTests.skills)
    func hasValidFrontmatterAndTheCurrentVersion(skill: String) throws {
        let release = try Self.release()
        let frontmatter = try Self.frontmatter(of: skill)

        #expect(Self.field("name: ", in: frontmatter) == skill)
        #expect(Self.field("description: ", in: frontmatter)?.isEmpty == false)
        #expect(Self.field("  library_version: ", in: frontmatter) == release)
    }

    @Test func shiprcBumpsExactlyTheSkillsOnDisk() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent(".shiprc"))
        let object = try JSONSerialization.jsonObject(with: data)
        let json = try #require(object as? [String: Any])
        let files = try #require(json["files"] as? [String: [String]])
        let listed = files.keys.filter { $0.hasPrefix("skills/") }.sorted()

        #expect(listed == Self.skills.map { "skills/\($0)/SKILL.md" }.sorted())

        // A bare [] entry would rewrite every occurrence of the version in a skill.
        let wrongPattern = listed.filter { files[$0] != [Self.shiprcPattern] }
        #expect(wrongPattern.isEmpty)
    }
}
