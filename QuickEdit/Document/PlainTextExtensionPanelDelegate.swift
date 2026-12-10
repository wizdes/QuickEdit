import AppKit
import ObjectiveC
import UniformTypeIdentifiers

/// Makes the Save panel's "If no extension is provided, use ".txt"." checkbox
/// do what it says.
///
/// With the checkbox on, the panel allows plain text and other types
/// (Document.m:1288-1290). On macOS 27 a name typed with no extension then
/// saves with none: "allow other types" lets "no extension" through. The
/// first UI test run (2026-10-24) saved "plain" instead of "plain.txt".
/// AppKit asks this delegate for the final name before it adds a required
/// extension and before it asks about replacing a file, so a name changed
/// here still gets the usual "replace?" question.
@MainActor
final class PlainTextExtensionPanelDelegate: NSObject, NSOpenSavePanelDelegate {
    private static var key: UInt8 = 0

    /// The document's own name (or a duplicate's bare name): kept as typed,
    /// never given ".txt" (R2F8).
    private var keptName: String?

    /// Sets a delegate on `panel` that lives as long as the panel. NSDocument
    /// sets no delegate of its own (measured 2026-10-24: nil in
    /// prepareSavePanel), so none is replaced; if one is there it stays.
    static func install(on panel: NSSavePanel, keeping name: String? = nil) {
        guard panel.delegate == nil else {
            FileHandle.standardError.write(Data("QuickEdit: the Save panel already has a delegate; \".txt\" is not added to bare names\n".utf8))
            return
        }
        let delegate = PlainTextExtensionPanelDelegate()
        delegate.keptName = name
        objc_setAssociatedObject(panel, &key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        panel.delegate = delegate
    }

    /// "name" becomes "name.txt" when `addsTxt` and the name has no
    /// extension; any other name is kept as typed (R2F1).
    /// A typed extension counts as a real one unless it is all digits
    /// ("Meeting 3.5", "notes 2026.12.09" get ".txt", X10), contains a space,
    /// or is longer than 15 characters. So app.conf, main.rs, x.go, .env.local
    /// keep their names, and so does a dotfile (".gitignore"). `kept` is the
    /// document's own file name, which is never changed.
    nonisolated static func filename(_ name: String, addsTxt: Bool, keeping kept: String? = nil) -> String {
        guard addsTxt, !name.isEmpty, name != kept else { return name }
        if name.hasPrefix("."), !name.dropFirst().contains(".") { return name }
        let ext = (name as NSString).pathExtension
        let looksLikeNumber = !ext.isEmpty && ext.allSatisfy { $0.isASCII && $0.isNumber }
        if ext.isEmpty || looksLikeNumber || ext.contains(" ") || ext.count > 15 { return name + ".txt" }
        return name
    }

    func panel(_ sender: Any, userEnteredFilename filename: String, confirmed okFlag: Bool) -> String? {
        guard okFlag, let panel = sender as? NSSavePanel else { return filename }
        // The checkbox on means plain text is an allowed type
        // (TextDocument.applyExtensionChoice); off means no types.
        let addsTxt = !panel.allowedContentTypes.isEmpty
        let name = Self.filename(filename, addsTxt: addsTxt, keeping: keptName)
        // M9: the sandboxed Save panel runs in another process and ignores
        // the name returned here (measured 2026-10-25: "plain" saved as
        // "plain"). With other types off for this one confirm, the panel adds
        // ".txt" itself. A typed extension such as "x.md" keeps other types on.
        if addsTxt { panel.allowsOtherFileTypes = name == filename }
        return name
    }
}
