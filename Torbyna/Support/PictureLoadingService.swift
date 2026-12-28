import Foundation
import TorbynaCore

/// Finds the pictures of formatted texts and downloads the ones that the texts only refer to.
@MainActor
final class PictureLoadingService {
    typealias Download = @Sendable (URL) async -> Data?

    /// For one text
    nonisolated static let limits = (count: 100, bytes: 100_000_000, together: 4)
    /// How often the preview may change while pictures come
    private static let step = Duration.milliseconds(300)

    private let download: Download
    private let onChange: (UUID) async -> Void
    private var tasks: [UUID: (task: Task<Void, Never>, downloads: Bool)] = [:]
    /// What could not be downloaded, so that every new selection does not ask the site again
    private var failures: [String: ContinuousClock.Instant] = [:]
    private let pause: Duration

    init(
        download: @escaping Download = PictureDownloader().download,
        pause: Duration = .seconds(60),
        onChange: @escaping (UUID) async -> Void
    ) {
        (self.download, self.pause, self.onChange) = (download, pause, onChange)
    }

    /// `downloads`: `false` only looks what the copy has. `isForced`: the user asked for it, so a recent failure does not matter.
    func load(_ id: UUID, from repository: DatabaseClipRepository, downloads: Bool, isForced: Bool = false) async {
        while let running = tasks[id] {
            await running.task.value
            // The same work has just been done.
            if running.downloads || !downloads, !isForced { return }
        }
        let task = Task(priority: .utility) { await run(id, repository, downloads, isForced) }
        tasks[id] = (task, downloads)
        await task.value
    }

    private func run(_ id: UUID, _ repository: DatabaseClipRepository, _ downloads: Bool, _ isForced: Bool) async {
        defer { tasks[id] = nil }
        let known = try? await repository.pictures(id)
        guard var links = try? await repository.findPictures(id) else { return }
        var isChanged = (try? await repository.pictures(id)) != known
        if downloads {
            links = links.filter { isForced || failures[$0.key].map { $0 + pause < .now } ?? true }
            isChanged = await loadAll(Array(links.prefix(Self.limits.count)), id, repository) || isChanged
        }
        if isChanged { await onChange(id) }
    }

    /// Returns whether there is something that the preview does not know about yet.
    private func loadAll(_ links: [PictureLink], _ id: UUID, _ repository: DatabaseClipRepository) async -> Bool {
        let download = download
        var waiting = links[...]
        var bytes = 0
        var isChanged = false
        var last = ContinuousClock.now
        await withTaskGroup(of: (PictureLink, Data?).self) { group in
            func start() {
                guard bytes < Self.limits.bytes, let link = waiting.popFirst() else { return }
                group.addTask { (link, await download(link.url)) }
            }
            for _ in 0..<Self.limits.together { start() }
            while let (link, data) = await group.next() {
                bytes += data?.count ?? 0
                if let data, (try? await repository.savePicture(data, key: link.key, of: id)) == true {
                    failures[link.key] = nil
                    isChanged = true
                } else {
                    failures[link.key] = .now
                }
                start()
                if isChanged, last + Self.step < .now {
                    await onChange(id)
                    (isChanged, last) = (false, .now)
                }
            }
        }
        return isChanged
    }
}
