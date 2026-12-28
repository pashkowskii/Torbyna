import Foundation
import Testing

@testable import TorbynaCore

/// Sizes of copied files. All files are made up.
struct FileSizeTests {
    private func inFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }

    @discardableResult private func write(_ count: Int, _ name: String, in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: count).write(to: url)
        return url
    }

    private func all(_ urls: [URL]) async -> [[URL: FileSize]] { await FileSize.sizes(of: urls).reduce(into: []) { $0.append($1) } }

    @Test func filesComeTogetherAndFoldersLater() async throws {
        try await inFolder { folder in
            let a = try write(1_500, "a.txt", in: folder)
            let empty = try write(0, "empty.txt", in: folder)
            let gone = folder.appending(path: "gone.txt")
            let reports = folder.appending(path: "Reports")
            let nothing = folder.appending(path: "Nothing")
            try write(100, "Reports/one.pdf", in: folder)
            try write(20, "Reports/2025/two.pdf", in: folder)
            try write(3, "Reports/.hidden", in: folder)
            try FileManager.default.createDirectory(at: nothing, withIntermediateDirectories: true)
            let urls = [reports, a, empty, gone, a, nothing, reports]
            let steps = await all(urls)
            #expect(steps == [[a: .bytes(1_500), empty: .bytes(0), gone: .missing], [reports: .bytes(123)], [nothing: .bytes(0)]])
            let sizes = steps.reduce(into: [:]) { $0.merge($1) { $1 } }
            #expect(FileSize.total(of: urls, in: sizes) == 1_500 * 2 + 123 * 2)
            #expect(
                FileSize.total(of: urls, in: steps[0]) == nil && FileSize.total(of: [gone], in: sizes) == nil
                    && FileSize.total(of: [empty], in: sizes) == 0
            )
        }
        #expect(await all([]).isEmpty)
    }

    @Test func linksInsideAFolderAreNotFollowed() async throws {
        try await inFolder { folder in
            let large = try write(50_000, "large.bin", in: folder)
            let inside = folder.appending(path: "Folder")
            try write(10, "Folder/small.txt", in: folder)
            try FileManager.default.createSymbolicLink(atPath: inside.appending(path: "link").path, withDestinationPath: large.path)
            // A circle would never end.
            try FileManager.default.createSymbolicLink(atPath: inside.appending(path: "circle").path, withDestinationPath: inside.path)
            let size = try #require(FileSize.folder(inside))
            #expect(size == 10 + large.path.utf8.count + inside.path.utf8.count)
            // The link itself leads to its file, as in the preview of pictures.
            let link = inside.appending(path: "link")
            #expect(await all([link]) == [[link: .bytes(50_000)]])
        }
    }

    @Test func aPartThatCannotBeReadGivesNoSize() async throws {
        try await inFolder { folder in
            try write(10, "Folder/open.txt", in: folder)
            let closed = try write(10, "Folder/Closed/a.txt", in: folder).deletingLastPathComponent()
            let url = folder.appending(path: "Folder")
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
            #expect(await all([url]) == [[url: .unknown]])
            // The file is there, but nobody may look at it.
            let inside = closed.appending(path: "a.txt")
            #expect(await all([inside]) == [[inside: .unknown]])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: closed.path)
            #expect(await all([url]) == [[url: .bytes(20)]])
        }
    }

    @Test func dataOfOtherAppsIsNotCounted() async throws {
        try await inFolder { folder in
            try write(10, "home/Library/a.txt", in: folder)
            try write(10, "home/Documents/b.txt", in: folder)
            try write(10, "home/Pictures/Photos Library.photoslibrary/c.jpg", in: folder)
            let home = folder.appending(path: "home")
            #expect(
                FileSize.folder(folder, home: home) == nil && FileSize.folder(home, home: home) == nil
                    && FileSize.folder(home.appending(path: "Library"), home: home) == nil
            )
            #expect(
                FileSize.folder(home.appending(path: "Documents"), home: home) == 10
                    && FileSize.folder(home.appending(path: "Pictures"), home: home) == nil
            )
            #expect(FileSize.folder(URL(filePath: "/")) == nil && FileSize.folder(.homeDirectory) == nil)
        }
    }

    @Test func countingStops() async throws {
        try await inFolder { folder in
            for index in 0..<20 { try write(1, "\(index).txt", in: folder) }
            var asked = 0
            #expect(
                FileSize.folder(
                    folder,
                    isStopped: {
                        asked += 1
                        return asked > 5
                    }
                ) == nil && asked == 6
            )
        }
    }
}
