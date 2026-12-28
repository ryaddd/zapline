#if canImport(SwiftUI)
import SwiftUI
import ZapCore

/// Télécharge films et épisodes un par un, et garde les fichiers dans le dossier de l'app.
@MainActor
public final class DownloadManager: NSObject, ObservableObject {
    public static let shared = DownloadManager()
    nonisolated public static let sessionID = "fr.zapline.telechargements"

    struct Progress: Equatable {
        var received: Int64
        /// Négatif ou nul si le serveur n'annonce pas la taille.
        var total: Int64
        /// Secondes avant la fin, une fois la vitesse connue.
        var remaining: TimeInterval?
        var bytesPerSecond: Double?
        var fraction: Double? { total > 0 ? Double(received) / Double(total) : nil }
    }

    @Published private(set) var queue: DownloadQueue
    @Published private(set) var progress: Progress?
    /// En pause le temps d'une lecture, quand l'abonnement n'autorise qu'une connexion.
    @Published private(set) var isHeld = false

    /// Construit l'adresse au dernier moment. Fourni par `AppModel` une fois les identifiants chargés.
    private var address: ((DownloadItem) -> URL?)?
    private let store: DiskStore
    private var task: URLSessionDownloadTask?
    private var lastUpdate = Date.distantPast
    private var rate = TransferRate()
    private lazy var session: URLSession = {
        #if os(iOS)
        // Continue quand l'app passe en arrière-plan.
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        configuration.sessionSendsLaunchEvents = true
        #else
        let configuration = URLSessionConfiguration.default
        #endif
        configuration.timeoutIntervalForResource = 7 * 86_400
        return URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    }()

    /// Secours quand le service d'arrière-plan d'iOS refuse une tâche sans raison : l'app télécharge alors elle-même.
    private lazy var foregroundSession = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
    private var inForeground: Set<String> = []

    private override init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var folder = base.appendingPathComponent("Zapline/Downloads")
        do {
            store = try DiskStore(folder: folder)
        } catch {
            fatalError("Dossier des téléchargements inaccessible : \(error)")
        }
        // Des gigaoctets que l'on peut retélécharger n'ont rien à faire dans la sauvegarde iCloud.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        queue = store.load(DownloadQueue.self, from: "queue.json") ?? DownloadQueue()
        super.init()
        _ = session
    }

    /// Reprend ce que le système a continué sans nous, puis lance la suite.
    func start(address: @escaping (DownloadItem) -> URL?) async {
        self.address = address
        let tasks = await session.allTasks
        if let running = queue.running {
            if let found = tasks.first(where: { $0.taskDescription == running.id && $0.state != .completed }) as? URLSessionDownloadTask {
                task = found
            } else if queue[running.id]?.state == .running {
                queue.set(running.id, .waiting)
            }
        }
        advance()
    }

    // MARK: - Actions

    func add(_ items: [DownloadItem]) {
        for item in items { queue.add(item) }
        advance()
    }

    func pause(_ id: String) {
        let wasRunning = queue.running?.id == id
        queue.set(id, .paused)
        if wasRunning { interrupt() }
        advance()
    }

    func resume(_ id: String) {
        queue.set(id, .waiting)
        advance()
    }

    func remove(_ id: String) {
        guard let item = queue[id] else { return }
        if item.state == .running {
            task?.cancel()
            task = nil
            progress = nil
        }
        queue.remove(id)
        store.remove(item.fileName)
        store.remove(resumeName(item))
        advance()
    }

    func hold(_ held: Bool) {
        guard held != isHeld else { return }
        isHeld = held
        if held, let running = queue.running {
            queue.set(running.id, .waiting)
            interrupt()
        }
        advance()
    }

    /// Fichier prêt à être lu sans connexion.
    func file(for id: String) -> URL? {
        guard let item = queue[id], item.state == .done else { return nil }
        let url = store.url(item.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Déroulement

    /// Arrête la tâche en gardant ce qui est déjà reçu.
    private func interrupt() {
        guard let stopped = task, let id = stopped.taskDescription, let item = queue[id] else { return }
        task = nil
        progress = nil
        let name = resumeName(item)
        stopped.cancel { [store] data in
            if let data { try? data.write(to: store.url(name), options: .atomic) }
        }
    }

    private func advance() {
        defer { save() }
        guard !isHeld, let address, let item = queue.next else { return }
        guard let url = address(item) else {
            queue.set(item.id, .failed, failure: "La source de cette vidéo a été supprimée.")
            return advance()
        }
        let session = inForeground.contains(item.id) ? foregroundSession : self.session
        let saved = store.url(resumeName(item))
        let new: URLSessionDownloadTask
        if let data = try? Data(contentsOf: saved) {
            new = session.downloadTask(withResumeData: data)
            try? FileManager.default.removeItem(at: saved)
        } else {
            new = session.downloadTask(with: HTTP.request(url))
        }
        new.taskDescription = item.id
        task = new
        progress = nil
        rate = TransferRate()
        queue.set(item.id, .running)
        new.resume()
    }

    private func save() { try? store.save(queue, as: "queue.json") }
    private func resumeName(_ item: DownloadItem) -> String { item.fileName + ".reprise" }

    private func received(_ id: String, _ written: Int64, _ total: Int64) {
        guard id == task?.taskDescription, lastUpdate.timeIntervalSinceNow < -0.5 else { return }
        if progress == nil, total > 0, let free = freeSpace, total - written > free {
            task?.cancel()
            finish(id, failure: "Pas assez de place : il faut \(total.fileSize), il reste \(free.fileSize).")
            return
        }
        lastUpdate = Date()
        rate.add(written)
        progress = Progress(received: written, total: total, remaining: rate.remaining(total: total), bytesPerSecond: rate.bytesPerSecond)
    }

    private var freeSpace: Int64? {
        (try? store.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    /// Le fichier temporaire disparaît au retour de cette fonction : il faut le déplacer tout de suite.
    private func downloaded(_ id: String, _ response: URLResponse?, _ location: URL) {
        guard let item = queue[id] else { return }
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            return finish(id, failure: status == 401 || status == 403
                ? "Le serveur refuse le téléchargement." : SourceError.http(status).localizedDescription)
        }
        // Certains serveurs répondent « 200 » avec une page d'erreur à la place de la vidéo.
        if let type = response?.mimeType, type.hasPrefix("text/") {
            return finish(id, failure: "Le serveur n'a pas renvoyé une vidéo.")
        }
        do {
            let target = store.url(item.fileName)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: location, to: target)
            let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            queue.set(id, .done, bytes: Int64(size))
            clearTask(id)
            advance()
        } catch {
            finish(id, failure: error.localizedDescription)
        }
    }

    private func finish(_ id: String, failure: String) {
        queue.set(id, .failed, failure: failure)
        clearTask(id)
        advance()
    }

    private func clearTask(_ id: String) {
        guard task?.taskDescription == id else { return }
        task = nil
        progress = nil
    }

    private func completed(_ finished: URLSessionTask, _ error: Error?) {
        guard let error, let id = finished.taskDescription, let item = queue[id] else { return }
        let details = error as NSError
        // Annulé par nous : pause, suppression ou manque de place, déjà traités.
        if details.code == NSURLErrorCancelled, finished !== task { return }
        guard item.state == .running else { return }
        #if os(iOS)
        if details.domain == NSURLErrorDomain, details.code == NSURLErrorUnknown, inForeground.insert(id).inserted {
            #if DEBUG
            // Jamais dans la version envoyée : l'adresse contient les identifiants.
            NSLog("%@", "Arrière-plan refusé, téléchargement dans l'app : \(details.userInfo)")
            #endif
            queue.set(id, .waiting)
            clearTask(id)
            return advance()
        }
        #endif
        if let data = details.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? data.write(to: store.url(resumeName(item)), options: .atomic)
        }
        finish(id, failure: error.localizedDescription)
    }

    #if DEBUG
    func loadDemo(_ demo: DownloadQueue) { queue = demo; progress = Progress(received: 412_000_000, total: 980_000_000, remaining: 170) }
    #endif
}

extension DownloadManager: URLSessionDownloadDelegate {
    // La session livre tout sur le fil principal (`delegateQueue: .main`).
    nonisolated public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                                       totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription else { return }
        MainActor.assumeIsolated { received(id, totalBytesWritten, totalBytesExpectedToWrite) }
    }

    nonisolated public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        MainActor.assumeIsolated { downloaded(id, downloadTask.response, location) }
    }

    nonisolated public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated { completed(task, error) }
    }
}

extension Int64 {
    var fileSize: String { formatted(.byteCount(style: .file)) }
}
#endif
