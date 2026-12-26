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
    case pendingUpload(String)  // diagnostic: which files, why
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

    /// One file that iCloud has not confirmed uploaded, with why.
    struct PendingUpload: Equatable {
        let name: String
        let reason: String  // uploading / error / conflict / not-ubiquitous / not-uploaded
    }

    /// Files in the cloud backup folder iCloud has NOT confirmed
    /// uploaded. Empty = truly complete. Values are read fresh every
    /// call: URL resource values are cached, and a cached
    /// "not uploaded" from right after the write kept the status
    /// orange forever although the files were already in iCloud.
    static func pendingUploads(cloudRoot: URL) -> [PendingUpload] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: cloudRoot.path)
        else { return [PendingUpload(name: "index.json", reason: "missing")] }
        var pending: [PendingUpload] = []
        var sawBackupFile = false
        for name in names.sorted() {
            // A ".name.icloud" placeholder exists only because the file
            // IS in iCloud (just not downloaded here): uploaded.
            if name.hasPrefix(".") && name.hasSuffix(".icloud") {
                sawBackupFile = true
                continue
            }
            if name.hasPrefix(".") { continue }  // temp files, .DS_Store
            var url = cloudRoot.appendingPathComponent(name)
            url.removeAllCachedResourceValues()
            guard let values = try? url.resourceValues(forKeys: [
                .isDirectoryKey, .isUbiquitousItemKey,
                .ubiquitousItemIsUploadedKey,
                .ubiquitousItemIsUploadingKey,
                .ubiquitousItemUploadingErrorKey,
                .ubiquitousItemHasUnresolvedConflictsKey])
            else {
                pending.append(PendingUpload(name: name, reason: "unreadable"))
                continue
            }
            if values.isDirectory == true { continue }
            sawBackupFile = true
            if values.isUbiquitousItem != true {
                pending.append(PendingUpload(name: name, reason: "not-ubiquitous"))
            } else if values.ubiquitousItemHasUnresolvedConflicts == true {
                // A conflict version blocks upload indefinitely.
                pending.append(PendingUpload(name: name, reason: "conflict"))
            } else if values.ubiquitousItemIsUploading == true {
                pending.append(PendingUpload(name: name, reason: "uploading"))
            } else if values.ubiquitousItemIsUploaded != true {
                // Not uploaded and not uploading: a past error (e.g.
                // storage was full) left it stranded; iCloud will not
                // retry on its own. retryStrandedUploads rewrites it.
                pending.append(PendingUpload(name: name, reason:
                    values.ubiquitousItemUploadingError != nil
                        ? "error" : "not-uploaded"))
            }
        }
        if !sawBackupFile {
            return [PendingUpload(name: "index.json", reason: "missing")]
        }
        return pending
    }

    static func allUploaded(cloudRoot: URL) -> Bool {
        pendingUploads(cloudRoot: cloudRoot).isEmpty
    }

    /// Plain summary code for the status line: "count|category".
    /// Never file names: the user sees how many files remain and a
    /// clear reason (uploading / error = space or connection / retry),
    /// rendered in plain Arabic/English by Settings.
    static func pendingSummary(_ pending: [PendingUpload]) -> String {
        let category: String
        if pending.contains(where: { $0.reason == "error" }) {
            category = "error"
        } else if pending.allSatisfy({ $0.reason == "uploading" }) {
            category = "uploading"
        } else if pending.contains(where: { $0.reason == "missing" }) {
            category = "missing"
        } else {
            category = "retry"
        }
        return "\(pending.count)|\(category)"
    }

    /// Resolve conflict versions (keep the current file) and rewrite
    /// stranded files byte-identically so iCloud uploads them again.
    /// Modification dates are preserved so sync never bounces.
    /// A pending set that has not changed for this long is stuck, not
    /// progressing: the last files sat at "uploading" for minutes
    /// although they were small, and nothing ever retried them.
    static func shouldKickStuckUploads(unchangedFor seconds: TimeInterval) -> Bool {
        seconds >= 60
    }

    private static var lastStrandedRetry: Date?
    /// force: the user tapped "Back up now" (or the watch saw the same
    /// pending set stuck for a minute) — retry immediately instead of
    /// waiting out the 10-minute throttle. includeUploading also kicks
    /// small files stuck in "uploading" by rewriting them; large files
    /// are left alone so a genuinely progressing upload never restarts.
    static func retryStrandedUploads(cloudRoot: URL, force: Bool = false,
                                     includeUploading: Bool = false) {
        // At most once per 10 minutes automatically: rewriting stranded
        // files on every sync restarted their uploads endlessly.
        if !force, let last = lastStrandedRetry,
           Date().timeIntervalSince(last) < 600 { return }
        lastStrandedRetry = Date()
        let fm = FileManager.default
        for item in pendingUploads(cloudRoot: cloudRoot)
        where item.reason != "missing"
            && (item.reason != "uploading" || includeUploading) {
            if item.reason == "uploading" {
                let size = (try? fm.attributesOfItem(
                    atPath: cloudRoot.appendingPathComponent(item.name).path))?[.size]
                    as? NSNumber
                if let size, size.int64Value > 25_000_000 { continue }
            }
            let url = cloudRoot.appendingPathComponent(item.name)
            if item.reason == "conflict" {
                try? NSFileVersion.removeOtherVersionsOfItem(at: url)
                if let current = NSFileVersion.currentVersionOfItem(at: url) {
                    current.isResolved = true
                }
                continue
            }
            guard let data = try? Data(contentsOf: url) else { continue }
            let date = modificationDate(url)
            try? coordinatedWrite(data, to: url)
            if let date {
                try? fm.setAttributes([.modificationDate: date],
                                      ofItemAtPath: url.path)
            }
        }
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
            .sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        var documents = Array(docs.values)
        for i in documents.indices {
            if let fid = documents[i].folderID, let target = remap[fid] {
                documents[i].folderID = target
            }
        }
        documents.sort { ($0.modifiedAt, $0.id.uuidString) > ($1.modifiedAt, $1.id.uuidString) }

        var signatures: [UUID: SignatureItem] = [:]
        for item in cloud.signatures + local.signatures { signatures[item.id] = item }
        var reminders: [UUID: ReminderItem] = [:]
        for item in cloud.reminders + local.reminders { reminders[item.id] = item }

        // Sorted output: the encoded index must be byte-identical for
        // identical content, or every sync rewrites it and re-uploads.
        return DocumentStore.Index(
            documents: documents,
            folders: folders,
            signatures: signatures.values.sorted { $0.id.uuidString < $1.id.uuidString },
            reminders: reminders.values.sorted { $0.id.uuidString < $1.id.uuidString },
            deletedIDs: tombstones.sorted { $0.uuidString < $1.uuidString })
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

        // A conflict version of any backup file blocks its upload
        // forever; keep the current version, drop the others.
        if let names = try? fm.contentsOfDirectory(atPath: cloudRoot.path) {
            for name in names where !name.hasPrefix(".") {
                let url = cloudRoot.appendingPathComponent(name)
                if (try? url.resourceValues(forKeys:
                    [.ubiquitousItemHasUnresolvedConflictsKey]))?
                    .ubiquitousItemHasUnresolvedConflicts == true {
                    try? NSFileVersion.removeOtherVersionsOfItem(at: url)
                    NSFileVersion.currentVersionOfItem(at: url)?.isResolved = true
                }
            }
        }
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
                // Identical bytes: touch nothing. Copying anyway (the
                // old date-only check) gave the copy a fresh date, so
                // the next sync copied it back the other way — every
                // sync re-uploaded everything and the status could
                // never turn green although the files were in iCloud.
                // Fast path: same size + same date (copies preserve
                // the source date) = same file; do not re-read large
                // PDFs/images byte-by-byte on every sync.
                let localAttrs = try? fm.attributesOfItem(atPath: local.path)
                let cloudAttrs = try? fm.attributesOfItem(atPath: cloud.path)
                if let ls = localAttrs?[.size] as? NSNumber,
                   let cs = cloudAttrs?[.size] as? NSNumber, ls == cs,
                   let ld = localAttrs?[.modificationDate] as? Date,
                   let cd = cloudAttrs?[.modificationDate] as? Date,
                   abs(ld.timeIntervalSince(cd)) < 1 {
                    continue
                }
                if fm.contentsEqual(atPath: local.path, andPath: cloud.path) {
                    continue
                }
                // Keep the newer copy on both sides.
                let localDate = modificationDate(local) ?? .distantPast
                let cloudDate = modificationDate(cloud) ?? .distantPast
                if localDate >= cloudDate { try copyReplacing(local, cloud) }
                else { try copyReplacing(cloud, local) }
            } else if localExists {
                try copyReplacing(local, cloud)
            } else if cloudExists {
                try copyReplacing(cloud, local)
            }
            // Referenced but missing on both sides: leave the record;
            // never invent or delete anything locally.
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(merged)
        // Write only on real change: rewriting an identical index
        // starts a fresh upload and keeps the status yellow forever.
        let localIndexURL = localRoot.appendingPathComponent("index.json")
        if (try? Data(contentsOf: localIndexURL)) != data {
            try data.write(to: localIndexURL, options: .atomic)
        }
        let cloudIndexURL = cloudRoot.appendingPathComponent("index.json")
        if (try? Data(contentsOf: cloudIndexURL)) != data {
            try coordinatedWrite(data, to: cloudIndexURL)
        }

        // Mirror permanent deletions into iCloud only, after the merged
        // index is safely written on both sides. Orphan files (deleted
        // documents, incl. their not-yet-downloaded placeholders) must
        // leave the container: a leftover orphan still counts as a
        // pending upload and kept the status orange forever although
        // the actual backup (index + live files) was complete.
        if let cloudFiles = try? fm.contentsOfDirectory(atPath: cloudRoot.path) {
            for name in cloudFiles {
                let bare = (name.hasPrefix(".") && name.hasSuffix(".icloud"))
                    ? String(name.dropFirst().dropLast(".icloud".count)) : name
                guard bare != "index.json", !bare.hasPrefix("."),
                      !referenced.contains(bare) else { continue }
                let url = cloudRoot.appendingPathComponent(name)
                var coordinatorError: NSError?
                NSFileCoordinator().coordinate(
                    writingItemAt: url, options: .forDeleting,
                    error: &coordinatorError) { target in
                    try? fm.removeItem(at: target)
                }
                if fm.fileExists(atPath: url.path) {
                    try? fm.removeItem(at: url)
                }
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
        // Keep the source date so the copy never looks "newer" than
        // the original and bounces back on the next sync.
        if let date = modificationDate(source) {
            try? fm.setAttributes([.modificationDate: date],
                                  ofItemAtPath: destination.path)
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
