import AppKit
import Synchronization
import UniformTypeIdentifiers

/// The app's NSDocumentController. Created in main.swift before anything asks
/// for `NSDocumentController.shared`, so it becomes the shared instance.
final class DocumentController: NSDocumentController {
    override init() {
        super.init()
        // TextEdit binds this to the AutosavingDelay default (DocumentController.m:72-77).
        autosavingDelay = TimeInterval(Defaults.integer(.autosavingDelay))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("DocumentController is built in code") }

    /// QuickEdit writes only plain text.
    override var defaultType: String? { TextDocument.plainTextType }

    /// A file of any text type (.md, .swift, .json, .html...) opens as
    /// `public.plain-text`, the one type QuickEdit writes, so Save and
    /// autosave can write it in place. TextEdit narrows types the same way
    /// (reference/apple/Document.m:80-100 and :167). A regular file of
    /// `public.data` (extension-less or unknown data: Makefile, README,
    /// .gitignore, *.conf) also opens as `public.plain-text`. Left as
    /// `public.data`, a Viewer type, its Save would never reach the file and
    /// AppKit would offer a Save panel. TextEdit sets the type after reading
    /// the file for the same reason (reference/apple/Document.m:236). Folders
    /// and packages keep their own type, so AppKit shows its "cannot open
    /// files in this format" error for them. AppKit calls this on background
    /// threads while it opens files, so it must not need the main actor; it
    /// reads the file's type itself instead of calling super.
    override nonisolated func typeForContents(of url: URL) throws -> String {
        let values = try url.resourceValues(forKeys: [.contentTypeKey, .isRegularFileKey])
        guard let type = values.contentType else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url])
        }
        if type.conforms(to: .text) { return TextDocument.plainTextType }
        if type.conforms(to: .data) {
            // R2F2 and the final review: only a file macOS knows no type for
            // (plain public.data, or a dynamic type such as .conf or a bare
            // Makefile) whose start is text becomes plain text. A known
            // non-text type (PDF, PNG, zip) and binary data stay public.data,
            // the Viewer type: shown, never saved in place.
            let unknown = type == .data || type.isDynamic
            if unknown, values.isRegularFile == true, try Self.startsAsText(url) {
                return TextDocument.plainTextType
            }
            return UTType.data.identifier
        }
        return type.identifier
    }

    /// Bytes read to decide whether a file of `public.data` is text.
    private nonisolated static let textSampleSize = 8192

    /// True when the file's first 8 KB is text: a UTF-8 or UTF-16 byte order
    /// mark, or no NUL byte and valid UTF-8. A character cut at the end of
    /// the sample is allowed (the file goes on past it). A legacy-encoded
    /// file with no extension (Latin 1, no NUL) is not text here: it keeps
    /// the Save As path, as before.
    nonisolated static func startsAsText(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer {
            do {
                try handle.close()
            } catch {
                FileHandle.standardError.write(Data("QuickEdit: could not close \(url.lastPathComponent) after reading its start: \(error)\n".utf8))
            }
        }
        let sample = [UInt8](try handle.read(upToCount: textSampleSize) ?? Data())
        let boms: [[UInt8]] = [[0xEF, 0xBB, 0xBF], [0xFF, 0xFE], [0xFE, 0xFF]]
        if boms.contains(where: { sample.starts(with: $0) }) { return true }
        if sample.contains(0) { return false }
        return isUTF8Prefix(sample, mayEndInsideCharacter: sample.count == textSampleSize)
    }

    /// True when `bytes` is valid UTF-8. With `mayEndInsideCharacter`, an
    /// incomplete multibyte character at the very end is allowed.
    nonisolated static func isUTF8Prefix(_ bytes: [UInt8], mayEndInsideCharacter: Bool) -> Bool {
        var end = bytes.count
        if mayEndInsideCharacter {
            // Find the last lead byte, at most 3 bytes back (a sequence is at most 4 bytes).
            var index = bytes.count - 1
            var continuation = 0
            while index >= 0, continuation < 3, bytes[index] & 0xC0 == 0x80 {
                index -= 1
                continuation += 1
            }
            if index >= 0 {
                let lead = bytes[index]
                let length = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC0 ? 2 : 1
                if length > 1, bytes.count - index < length { end = index }
            }
        }
        return String(bytes: bytes[0..<end], encoding: .utf8) != nil
    }

    // MARK: Open panel encoding (reference/apple/DocumentController.m:296-338)

    /// The Open panel's encoding choice per file, from the panel (main
    /// thread) to that file's read (a background thread). The read takes its
    /// entry; the open's completion clears any entry no read took (the file
    /// was already open). Keys are resolved paths. A stored nil is an
    /// explicit "Automatic".
    private nonisolated static let openPanelEncodings = Mutex<[String: String.Encoding?]>([:])

    private nonisolated static func key(_ url: URL) -> String { url.resolvingSymlinksInPath().path }

    /// The Open panel's choice for `url`, removed as it is read: nil when the
    /// file was not opened from the Open panel, `.some(nil)` for Automatic.
    nonisolated static func takeOpenPanelEncoding(for url: URL) -> String.Encoding?? {
        openPanelEncodings.withLock { $0.removeValue(forKey: key(url)) }
    }

    nonisolated static func setOpenPanelEncoding(_ encoding: String.Encoding?, for urls: [URL]) {
        openPanelEncodings.withLock { choices in
            for url in urls { choices[key(url)] = .some(encoding) }
        }
    }

    /// Adds "Plain Text Encoding:" with Automatic first, starting at the
    /// `PlainTextEncoding` default. The choice applies only to the files
    /// opened from this panel.
    override func beginOpenPanel(_ openPanel: NSOpenPanel, forTypes inTypes: [String]?,
                                 completionHandler: @escaping (Int) -> Void) {
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 628, height: 58))
        let label = NSTextField(labelWithString: "Plain Text Encoding:")
        label.alignment = .right
        label.frame = NSRect(x: 99, y: 22, width: 132, height: 17)
        accessory.addSubview(label)
        let popUp = EncodingPopUpButton(selected: TextDocument.defaultOpenEncoding(), includeAutomatic: true)
        popUp.identifier = NSUserInterfaceItemIdentifier("openEncoding")
        popUp.frame = NSRect(x: 234, y: 16, width: 293, height: 26)
        accessory.addSubview(popUp)
        openPanel.accessoryView = accessory
        openPanel.isAccessoryViewDisclosed = true
        super.beginOpenPanel(openPanel, forTypes: inTypes) { result in
            if result == NSApplication.ModalResponse.OK.rawValue {
                Self.setOpenPanelEncoding(popUp.selectedEncoding, for: openPanel.urls)
            }
            completionHandler(result)
        }
    }

    // MARK: Transient untitled window (reference/apple/DocumentController.m:153-277)

    /// Set while a file is on its way to replace the transient window; other
    /// files opened meanwhile wait here so they cascade from the replaced
    /// window, as in TextEdit. Main thread only: AppKit calls the open
    /// completion handlers on the main thread, so no locks are needed.
    private var replacingTransient = false
    private var deferredDocuments: [NSDocument] = []

    /// The untitled window made by the launch (open-application) or Dock
    /// (reopen-application) Apple event is transient. File > New is not.
    override func openUntitledDocumentAndDisplay(_ displayDocument: Bool) throws -> NSDocument {
        let document = try super.openUntitledDocumentAndDisplay(displayDocument)
        if documents.count == 1, let textDocument = document as? TextDocument,
           let event = NSAppleEventManager.shared().currentAppleEvent, event.eventClass == kCoreEventClass,
           event.eventID == kAEOpenApplication || event.eventID == kAEReopenApplication {
            textDocument.isTransient = true
        }
        return document
    }

    /// Quit (1.2.0): blank untitled documents go first, with no question
    /// and no autosaved copy, so they do not come back at the next launch.
    override func reviewUnsavedDocuments(withAlertTitle title: String?, cancellable: Bool, delegate: Any?,
                                         didReviewAllSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        TextDocument.discardBlankUntitledDocuments(closing: false)
        super.reviewUnsavedDocuments(withAlertTitle: title, cancellable: cancellable, delegate: delegate,
                                     didReviewAllSelector: didReviewAllSelector, contextInfo: contextInfo)
    }

    /// A second document ends the first one's transient state.
    override func addDocument(_ document: NSDocument) {
        if documents.count == 1, let first = documents.first as? TextDocument, first.isTransient {
            first.isTransient = false
        }
        super.addDocument(document)
    }

    private func transientDocumentToReplace() -> TextDocument? {
        guard documents.count == 1, let only = documents.first as? TextDocument,
              only.isTransientAndCanBeReplaced else { return nil }
        return only
    }

    override func openDocument(withContentsOf url: URL, display displayDocument: Bool,
                               completionHandler originalHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        // A file that was already open is not read again; drop its choice.
        let completionHandler: (NSDocument?, Bool, Error?) -> Void = { document, wasOpen, error in
            _ = Self.takeOpenPanelEncoding(for: url)
            originalHandler(document, wasOpen, error)
        }
        guard displayDocument else {
            // Opens without a window (none in M2) leave the transient window alone.
            super.openDocument(withContentsOf: url, display: false, completionHandler: completionHandler)
            return
        }
        if let transient = transientDocumentToReplace() {
            // Claim it now so files opened meanwhile do not claim it too.
            transient.isTransient = false
            replacingTransient = true
            super.openDocument(withContentsOf: url, display: false) { document, wasOpen, error in
                if let document {
                    // The read ran on another thread; the user may have typed
                    // into, saved, or opened a sheet on the untitled window
                    // meanwhile. Then it stays, and the file gets its own window.
                    if self.canStillReplace(transient) {
                        self.replace(transient, with: document)
                    } else {
                        self.display(document)
                    }
                }
                self.replacingTransient = false
                let waiting = self.deferredDocuments
                self.deferredDocuments = []
                for other in waiting { self.display(other) }
                completionHandler(document, wasOpen, error)
            }
        } else if replacingTransient {
            super.openDocument(withContentsOf: url, display: false) { document, wasOpen, error in
                if let document {
                    if self.replacingTransient { self.deferredDocuments.append(document) } else { self.display(document) }
                }
                completionHandler(document, wasOpen, error)
            }
        } else {
            super.openDocument(withContentsOf: url, display: true, completionHandler: completionHandler)
        }
    }

    private func canStillReplace(_ transient: TextDocument) -> Bool {
        documents.contains(transient) && !transient.isDocumentEdited && transient.fileURL == nil
            && !transient.windowControllers.contains { $0.window?.attachedSheet != nil }
    }

    /// Closes the transient document and shows `document` in a window with
    /// the same frame. (TextEdit moves the window controller itself across;
    /// a new window at the old frame looks the same and keeps each window
    /// controller tied to one text storage.)
    private func replace(_ transient: TextDocument, with document: NSDocument) {
        let frame = transient.windowControllers.first?.window?.frame
        transient.close()
        if document.windowControllers.isEmpty { document.makeWindowControllers() }
        if let frame, let window = document.windowControllers.first?.window {
            window.setFrame(frame, display: false)
        }
        document.showWindows()
        // The window now shows other text; tell VoiceOver (DocumentController.m:207-213).
        if let textView = (document.windowControllers.first as? DocumentWindowController)?.textView {
            NSAccessibility.post(element: textView, notification: .valueChanged)
        }
    }

    private func display(_ document: NSDocument) {
        if document.windowControllers.isEmpty { document.makeWindowControllers() }
        document.showWindows()
    }
}
