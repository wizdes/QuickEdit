import AppKit
import XCTest
@testable import QuickEdit

/// App Store screenshots (1.3.0). Draws real QuickEdit windows off screen,
/// which works with the screen locked, and places each on a 2880 x 1800
/// canvas with a caption. Writes PNGs to `AppStoreShots` in the test host's
/// temporary folder; `docs/appstore/screenshots/make.sh` copies them out.
@MainActor
final class AppStoreScreenshotTests: XCTestCase {
    private var documents: [TextDocument] = []
    private var savedLineNumbers: Any?

    override func setUp() async throws {
        savedLineNumbers = Defaults.store.object(forKey: Defaults.showLineNumbersKey)
        Defaults.store.set(true, forKey: Defaults.showLineNumbersKey)
    }

    override func tearDown() async throws {
        for document in documents { document.close() }
        documents.removeAll()
        Defaults.store.set(savedLineNumbers, forKey: Defaults.showLineNumbersKey)
    }

    static var outputFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("AppStoreShots", isDirectory: true)
    }

    // MARK: Shots

    func testMakeAppStoreScreenshots() throws {
        try FileManager.default.createDirectory(at: Self.outputFolder, withIntermediateDirectories: true)
        let shots: [(name: String, caption: String, sub: String, text: String, title: String, dark: Bool, pages: Bool)] = [
            ("1-notes", "Plain text, nothing else.", "Opens in a blink. Line numbers and a map of the whole file.",
             Self.notesText, "Trip notes.md", false, false),
            ("2-config", "Config files and dotfiles, saved in place.", "Line endings, encoding and every byte you did not touch stay as they were.",
             Self.configText, "nginx.conf", true, false),
        ]
        for shot in shots {
            let window = try makeWindow(text: shot.text, title: shot.title, dark: shot.dark, pages: shot.pages)
            let windowImage = try render(window)
            let canvas = compose(windowImage, caption: shot.caption, sub: shot.sub, dark: shot.dark)
            try save(canvas, name: shot.name)
        }
        // No Settings shot: off screen, its tab control draws as a dark bar
        // without labels. Take that one from a real screen.
    }

    private func save(_ canvas: NSImage, name: String) throws {
        let url = Self.outputFolder.appendingPathComponent("\(name).png")
        try png(canvas, size: NSSize(width: 2880, height: 1800)).write(to: url)
        let check = try XCTUnwrap(NSBitmapImageRep(data: try Data(contentsOf: url)))
        XCTAssertEqual(check.pixelsWide, 2880, name)
        XCTAssertEqual(check.pixelsHigh, 1800, name)
    }

    // MARK: Window

    private func makeWindow(text: String, title: String, dark: Bool, pages: Bool) throws -> NSWindow {
        let document = TextDocument()
        document.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0),
                                               with: NSAttributedString(string: text, attributes: TextViewFactory.plainTextAttributes()))
        document.makeWindowControllers()
        documents.append(document)
        let controller = try XCTUnwrap(document.windowControllers.first as? DocumentWindowController)
        let window = try XCTUnwrap(controller.window)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.title = title
        window.setContentSize(NSSize(width: 900, height: 540))
        if pages { document.togglePageBreaks(nil) }
        window.orderFront(nil)
        window.layoutIfNeeded()
        for view in controller.textViews { view.setSelectedRange(NSRange(location: 0, length: 0)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.displayIfNeeded()
        return window
    }

    /// The whole window, title bar included (the frame view above the content view).
    private func render(_ window: NSWindow) throws -> NSBitmapImageRep {
        let frameView = try XCTUnwrap(window.contentView?.superview)
        let bounds = frameView.bounds
        // Drawn at 2x whatever the display, so the canvas stays sharp.
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = bounds.size
        frameView.cacheDisplay(in: bounds, to: rep)
        return rep
    }

    // MARK: Canvas

    private func compose(_ windowRep: NSBitmapImageRep, caption: String, sub: String, dark: Bool) -> NSImage {
        let size = NSSize(width: 1440, height: 900)  // points; drawn at 2x = 2880 x 1800
        let image = NSImage(size: size, flipped: false) { rect in
            let top = dark ? NSColor(srgbRed: 0.10, green: 0.12, blue: 0.17, alpha: 1) : NSColor(srgbRed: 0.88, green: 0.92, blue: 0.97, alpha: 1)
            let bottom = dark ? NSColor(srgbRed: 0.05, green: 0.06, blue: 0.09, alpha: 1) : NSColor(srgbRed: 0.97, green: 0.98, blue: 1, alpha: 1)
            NSGradient(starting: bottom, ending: top)?.draw(in: rect, angle: 90)
            let ink = dark ? NSColor(white: 0.95, alpha: 1) : NSColor(srgbRed: 0.08, green: 0.12, blue: 0.19, alpha: 1)
            let subInk = dark ? NSColor(white: 0.72, alpha: 1) : NSColor(srgbRed: 0.30, green: 0.36, blue: 0.45, alpha: 1)
            let center = NSMutableParagraphStyle()
            center.alignment = .center
            (caption as NSString).draw(in: NSRect(x: 60, y: 790, width: 1320, height: 64), withAttributes: [
                .font: NSFont.systemFont(ofSize: 46, weight: .semibold), .foregroundColor: ink, .paragraphStyle: center])
            (sub as NSString).draw(in: NSRect(x: 60, y: 748, width: 1320, height: 34), withAttributes: [
                .font: NSFont.systemFont(ofSize: 22), .foregroundColor: subInk, .paragraphStyle: center])
            // The window, scaled to fit under the caption, with a soft shadow.
            let points = windowRep.size
            let box = NSSize(width: 1240, height: 690)
            let scale = min(box.width / points.width, box.height / points.height)
            let drawn = NSSize(width: points.width * scale, height: points.height * scale)
            let frame = NSRect(x: (rect.width - drawn.width) / 2, y: 30 + (box.height - drawn.height) / 2,
                               width: drawn.width, height: drawn.height)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowBlurRadius = 30
            shadow.shadowOffset = NSSize(width: 0, height: -10)
            shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.6 : 0.25)
            shadow.set()
            NSBezierPath(roundedRect: frame, xRadius: 12, yRadius: 12).fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: frame, xRadius: 12, yRadius: 12).addClip()
            windowRep.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        return image
    }

    private func png(_ image: NSImage, size: NSSize) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    // MARK: Sample text (made up for the screenshots)

    static let notesText = """
    # Lisbon, May 14–21

    ## Flights
    - Out: Sat May 14, 07:40, arrives 19:05 local
    - Back: Sun May 21, 11:15
    - Seats 23A and 23B, one checked bag

    ## Where we stay
    Alfama, small flat near the Miradouro de Santa Luzia.
    Check-in after 15:00, keys in the lockbox (code in the booking email).

    ## Day by day
    Sat  Arrive, walk down to the river, dinner close to the flat
    Sun  Tram 28 early before the crowds, Castelo de São Jorge
    Mon  Belém: the tower, the monastery, pastéis at the old bakery
    Tue  Day trip to Sintra, train from Rossio at 08:41
    Wed  LX Factory, Time Out Market for lunch, sunset at Ponte 25 de Abril
    Thu  Cascais by train, beach if it is warm, back for fado at night
    Fri  Slow day: Gulbenkian museum and garden, pack
    Sun  Taxi at 08:30

    ## To book
    [x] Sintra palace tickets (timed entry 10:30)
    [x] Fado dinner, Thursday 20:00
    [ ] Rental bikes for Wednesday
    [ ] Ask the host about a late checkout

    ## Packing
    Light jacket, walking shoes, sunglasses, adapter (type F),
    swimsuit, a small backpack for day trips, refillable bottle.

    ## Phrases
    Bom dia – good morning
    Obrigado / obrigada – thank you
    A conta, por favor – the bill, please
    Quanto custa? – how much is it?

    ## Budget
    Flat          612.00
    Trains         48.40
    Sintra         38.00
    Food (est.)   420.00
    Total        1118.40

    ## Notes
    Most museums close on Mondays except in Belém.
    Card works almost everywhere; keep some coins for the trams.
    """

    static let configText = """
    # /etc/nginx/sites-available/notes.example
    server {
        listen 443 ssl;
        http2 on;
        server_name notes.example;

        ssl_certificate     /etc/letsencrypt/live/notes.example/fullchain.pem;
        ssl_certificate_key /etc/letsencrypt/live/notes.example/privkey.pem;

        root /var/www/notes;
        index index.html;

        # Static files are cached for a week.
        location ~* \\.(css|js|png|svg|woff2)$ {
            expires 7d;
            add_header Cache-Control "public";
        }

        location /api/ {
            proxy_pass http://127.0.0.1:5420/;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_read_timeout 60s;
        }

        location / {
            try_files $uri $uri/ /index.html;
        }

        gzip on;
        gzip_types text/plain text/css application/json application/javascript;
    }

    server {
        listen 80;
        server_name notes.example;
        return 301 https://$host$request_uri;
    }
    """
}
