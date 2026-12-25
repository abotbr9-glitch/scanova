import Foundation

/// Optional iCloud backup state shown to the user. The backup lives in
/// the user's own iCloud Documents container; the developer has no
/// server and never receives the files.
enum ICloudStatus: Equatable {
    case off
    case syncing
    /// Written into the iCloud container but the upload to Apple's
    /// servers has not finished yet: deleting the app now can still
    /// lose the copy, and the UI must say so plainly.
    case pendingUpload
    case synced(Date)
    case unavailable(String)  // precise reason, shown in the UI
    case failed(String)       // sync error; local files are untouched
}

enum ICloudBackup {
    static let containerID = "iCloud.com.sultan509.scanova"
    static let enabledKey = "scanova.icloudBackup"

    /// The backup folder inside the user's iCloud container, or nil when
    /// iCloud is unavailable (signed out, disabled, or no entitlement).
    /// This call can block briefly; call it off the main thread.
    /// Why the container could not be reached, in plain words for the UI.
    enum ContainerResult {
        case ok(URL)
        case signedOut          // no iCloud account on this device
        case containerMissing   // signed in, but no container (entitlement/provisioning)
        var root: URL? { if case .ok(let u) = self { return u }; return nil }
        var reason: String {
            switch self {
            case .ok: return ""
            case .signedOut: return "signed-out"
            case .containerMissing: return "container-missing"
            }
        }
    }

    /// Resolve the container the way global apps do: ask FileManager for
    /// the ubiquity container directly (blocking; background queue only).
    /// The identity token only distinguishes signed-out from a missing
    /// container; it never gates access by itself. A freshly provisioned
    /// container can take a few seconds to appear, so retry briefly.
    static func resolveContainer(retries: Int = 5) -> ContainerResult {
        for attempt in 0...retries {
            if let container = FileManager.default
                .url(forUbiquityContainerIdentifier: containerID) {
                return .ok(container
                    .appendingPathComponent("Documents", isDirectory: true)
                    .appendingPathComponent("PAXDOCBackup", isDirectory: true))
            }
            if attempt < retries { Thread.sleep(forTimeInterval: 1) }
        }
        return FileManager.default.ubiquityIdentityToken == nil
            ? .signedOut : .containerMissing
    }

    static func cloudRoot() -> URL? { resolveContainer(retries: 0).root }

    static func hasCloudBackup() -> Bool {
        guard let root = cloudRoot() else { return false }
        let index = root.appendingPathComponent("index.json")
        if FileManager.default.fileExists(atPath: index.path) { return true }
        // Not-yet-downloaded placeholder: .index.json.icloud
        let placeholder = root.appendingPathComponent(".index.json.icloud")
        return FileManager.default.fileExists(atPath: placeholder.path)
    }

    /// Reliable backup detection after a reinstall. A plain file check
    /// misses a backup whose files iCloud has not materialized on this
    /// device yet, so also run an NSMetadataQuery over the container
    /// (it sees not-yet-downloaded items) regardless of the toggle.
    /// Calls back on the main queue; true as soon as the backup index
    /// is seen, false after the timeout.
    static func detectCloudBackup(timeout: TimeInterval = 10,
                                  completion: @escaping (Bool) -> Void) {
        if hasCloudBackup() { completion(true); return }
        // No ubiquitous container in unit tests / unsigned simulator.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            completion(false); return
        }
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K == %@",
                                      NSMetadataItemFSNameKey, "index.json")
        var finished = false
        var observers: [NSObjectProtocol] = []
        func finish(_ found: Bool) {
            guard !finished else { return }
            finished = true
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            query.stop()
            completion(found)
        }
        func scan() -> Bool {
            for case let item as NSMetadataItem in query.results {
                guard let path = item.value(forAttribute: NSMetadataItemPathKey) as? String
                else { continue }
                if path.contains("PAXDOCBackup/index.json") { return true }
            }
            return hasCloudBackup()
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidUpdate, object: query, queue: .main) { _ in
            if scan() { finish(true) }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidFinishGathering, object: query,
            queue: .main) { _ in
            if scan() { finish(true) }
        })
        query.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
            finish(scan())
        }
    }

    /// True only when every file in the cloud backup folder has
    /// actually finished uploading to iCloud (not merely been written
    /// into the local container). Non-ubiquitous files count as not
    /// uploaded.
    static func allUploaded(cloudRoot: URL) -> Bool {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: cloudRoot.path),
              !names.isEmpty else { return false }
        for name in names where !name.hasPrefix(".") {
            let url = cloudRoot.appendingPathComponent(name)
            guard let values = try? url.resourceValues(forKeys: [
                .isUbiquitousItemKey, .ubiquitousItemIsUploadingKey,
                .ubiquitousItemUploadingErrorKey]),
                  values.isUbiquitousItem == true,
                  values.ubiquitousItemIsUploading != true,
                  values.ubiquitousItemUploadingError == nil
            else { return false }
        }
        return true
    }

    // MARK: Merge (pure, unit-tested)

    /// Union of local and cloud indexes. Newer document wins; documents
    /// deleted permanently on either side (tombstones) stay deleted, so a
    /// restore never resurrects a file the user destroyed. Folders with
    /// the same name are de-duplicated and document folder links remapped.
    static func merge(local: DocumentStore.Index,
                      cloud: DocumentStore.Index) -> DocumentStore.Index {
        let tombstones = Set(local.deletedIDs ?? []).union(cloud.deletedIDs ?? [])

        var docs: [UUID: ScanDocument] = [:]
        for doc in cloud.documents + local.documents where !tombstones.contains(doc.id) {
            if let existing = docs[doc.id], existing.modifiedAt >= doc.modifiedAt { continue }
            docs[doc.id] = doc
        }

        // Folders: union by id, then collapse same-name duplicates.
        var foldersByID: [UUID: DocFolder] = [:]
        for folder in cloud.folders + local.folders { foldersByID[folder.id] = folder }
        var canonicalByName: [String: UUID] = [:]
        var remap: [UUID: UUID] = [:]
        for folder in foldersByID.values.sorted(by: { $0.createdAt < $1.createdAt }) {
            if let canonical = canonicalByName[folder.name] {
                remap[folder.id] = canonical
            } else {
                canonicalByName[folder.name] = folder.id
            }
        }
        let folders = foldersByID.values
            .filter { remap[$0.id] == nil }
            .sorted { $0.createdAt < $1.createdAt }
        var documents = Array(docs.values)
        for i in documents.indices {
            if let fid = documents[i].folderID, let target = remap[fid] {
                documents[i].folderID = target
            }
        }
        documents.sort { $0.modifiedAt > $1.modifiedAt }

        var signatures: [UUID: SignatureItem] = [:]
        for item in cloud.signatures + local.signatures { signatures[item.id] = item }
        var reminders: [UUID: ReminderItem] = [:]
        for item in cloud.reminders + local.reminders { reminders[item.id] = item }

        return DocumentStore.Index(
            documents: documents,
            folders: folders,
            signatures: Array(signatures.values),
            reminders: Array(reminders.values),
            deletedIDs: Array(tombstones))
    }

    /// File names the merged index references (PDFs, page images, signatures).
    static func referencedFiles(_ index: DocumentStore.Index) -> Set<String> {
        var names = Set<String>()
        for doc in index.documents {
            names.insert(doc.fileName)
            names.formUnion(doc.pageImageNames)
        }
        for sig in index.signatures { names.insert(sig.imageName) }
        return names
    }

    // MARK: File sync (blocking; call off the main thread)

    /// Merge local + cloud, copy referenced files both ways, write the
    /// merged index to both sides, and remove cloud copies of files the
    /// merged index no longer references (permanently deleted documents).
    /// Local files are never deleted here: any failure throws and the
    /// local library stays exactly as it was.
    static func performSync(localRoot: URL, cloudRoot: URL) throws -> DocumentStore.Index {
        let fm = FileManager.default
        try fm.createDirectory(at: cloudRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: localRoot, withIntermediateDirectories: true)

        let localIndex = readIndex(localRoot) ?? DocumentStore.Index()
        downloadIfNeeded(cloudRoot.appendingPathComponent("index.json"))
        let cloudIndex = readIndex(cloudRoot) ?? DocumentStore.Index()
        let merged = merge(local: localIndex, cloud: cloudIndex)
        let referenced = referencedFiles(merged)

        for name in referenced {
            let local = localRoot.appendingPathComponent(name)
            let cloud = cloudRoot.appendingPathComponent(name)
            downloadIfNeeded(cloud)
            let localExists = fm.fileExists(atPath: local.path)
            let cloudExists = fm.fileExists(atPath: cloud.path)
            if localExists && cloudExists {
                // Keep the newer copy on both sides.
                let localDate = modificationDate(local) ?? .distantPast
                let cloudDate = modificationDate(cloud) ?? .distantPast
                if localDate > cloudDate { try copyReplacing(local, cloud) }
                else if cloudDate > localDate { try copyReplacing(cloud, local) }
            } else if localExists {
                try copyReplacing(local, cloud)
            } else if cloudExists {
                try copyReplacing(cloud, local)
            }
            // Referenced but missing on both sides: leave the record;
            // never invent or delete anything locally.
        }

        let data = try JSONEncoder().encode(merged)
        try data.write(to: localRoot.appendingPathComponent("index.json"), options: .atomic)
        try coordinatedWrite(data, to: cloudRoot.appendingPathComponent("index.json"))

        // Mirror permanent deletions into iCloud only, after the merged
        // index is safely written on both sides.
        if let cloudFiles = try? fm.contentsOfDirectory(atPath: cloudRoot.path) {
            for name in cloudFiles where name != "index.json"
                && !name.hasPrefix(".") && !referenced.contains(name) {
                try? fm.removeItem(at: cloudRoot.appendingPathComponent(name))
            }
        }
        return merged
    }

    /// Remove the whole iCloud backup copy. Local files are untouched.
    static func deleteCloudBackup() throws {
        guard let root = cloudRoot() else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.removeItem(at: root)
    }

    // MARK: Helpers

    private static func readIndex(_ root: URL) -> DocumentStore.Index? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("index.json"))
        else { return nil }
        return try? JSONDecoder().decode(DocumentStore.Index.self, from: data)
    }

    private static func downloadIfNeeded(_ url: URL) {
        let fm = FileManager.default
        let placeholder = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).icloud")
        guard fm.fileExists(atPath: placeholder.path) else { return }
        try? fm.startDownloadingUbiquitousItem(at: url)
        // Wait briefly for iCloud to materialize the file.
        for _ in 0..<50 {
            if fm.fileExists(atPath: url.path) { return }
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    private static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private static func copyReplacing(_ source: URL, _ destination: URL) throws {
        let fm = FileManager.default
        let temp = destination.deletingLastPathComponent()
            .appendingPathComponent(".paxdoc-tmp-\(UUID().uuidString)")
        try fm.copyItem(at: source, to: temp)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: temp)
        } else {
            try fm.moveItem(at: temp, to: destination)
        }
    }

    private static func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordinatorError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing,
                                       error: &coordinatorError) { target in
            do { try data.write(to: target, options: .atomic) }
            catch { writeError = error }
        }
        if let coordinatorError { throw coordinatorError }
        if let writeError { throw writeError }
    }
}
