import XCTest

final class ReaderJourney: XCTestCase {
    let app = XCUIApplication()

    @MainActor override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchEnvironment["VERSO_UI_TEST"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.buttons["resume"].waitForExistence(timeout: 20))
    }

    @MainActor private func capture(_ name: String, wholeScreen: Bool = false) {
        let photo = XCTAttachment(screenshot: wholeScreen ? XCUIScreen.main.screenshot() : app.screenshot())
        photo.name = name
        photo.lifetime = .keepAlways
        add(photo)
    }

    @MainActor private var text: XCUIElement { app.textViews["chapterText"] }

    @MainActor private func page() -> Int {
        let count = app.staticTexts["pageCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 6))
        let label = count.label
        if app.buttons["readerMenu"].exists {
            XCTAssertTrue(label.contains(" из "), label)
        } else {
            XCTAssertNotNil(Int(label), label)
        }
        XCTAssertFalse(label.contains("%"))
        return Int(label.components(separatedBy: " из ").first ?? "") ?? 0
    }

    @MainActor private func controls() {
        let menu = app.buttons["readerMenu"]
        if !menu.exists {
            app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.48)).tap()
        }
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
    }

    @MainActor private func openMenu(_ choice: String, screenshot: Bool = false) {
        controls()
        app.buttons["readerMenu"].tap()
        let button = app.buttons[choice].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        if screenshot { capture("Menu") }
        button.tap()
    }

    @MainActor func testAnchorAndSwiping() throws {
        let url = try XCTUnwrap(
            URL(
                string:
                    "polya-reader://read/adac7f42bcc3f3e84193bf31c1122c0cd108c6c460d5d45a4c42207e0256cea5/1/0/6CC9B044-C838-46E2-8B1B-DC9624C260F5?length=10"
            ))
        app.open(url)
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        capture("Anchor")
        let start = page()
        XCTAssertGreaterThan(start, 1)
        text.swipeLeft()
        XCTAssertEqual(page(), start + 1)
        openMenu("Темы и настройки")
        app.buttons["readingMode"].tap()
        app.buttons["Прокрутка"].tap()
        app.buttons["Закрыть"].firstMatch.tap()
        text.swipeUp()
        capture("Scroll")
    }

    @MainActor func testPageModes() {
        app.buttons["resume"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        func point(_ x: CGFloat) -> XCUICoordinate {
            text.coordinate(withNormalizedOffset: .init(dx: x, dy: 0.46))
        }
        XCTAssertEqual(page(), 1)
        point(0.7).press(forDuration: 0.06, thenDragTo: point(0.55), withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertEqual(page(), 1)
        point(0.8).press(forDuration: 0.06, thenDragTo: point(0.21), withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertEqual(page(), 2)
        point(0.91).tap()
        XCTAssertEqual(page(), 3)
        text.swipeRight()
        XCTAssertEqual(page(), 2)
        point(0.08).tap()
        XCTAssertEqual(page(), 1)
        openMenu("Темы и настройки")
        let mode = app.buttons["readingMode"]
        XCTAssertEqual(mode.value as? String, "Слайд")
        mode.tap()
        XCTAssertTrue(app.buttons["Без анимации"].waitForExistence(timeout: 3))
        capture("PageModes")
        app.buttons["Без анимации"].tap()
        XCTAssertEqual(mode.value as? String, "Без анимации")
        app.buttons["Закрыть"].firstMatch.tap()
        point(0.91).tap()
        XCTAssertEqual(page(), 2)
        text.swipeRight()
        XCTAssertEqual(page(), 1)
        openMenu("Темы и настройки")
        mode.tap()
        app.buttons["Слайд"].tap()
        XCTAssertEqual(mode.value as? String, "Слайд")
    }

    @MainActor func testRailAndReturn() {
        app.buttons["resume"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        XCTAssertEqual(page(), 1)
        XCTAssertFalse(app.buttons["readerMenu"].exists)
        XCTAssertFalse(app.buttons["Закладка"].exists)
        XCTAssertFalse(app.sliders.firstMatch.exists)
        capture("Reader")
        text.swipeLeft()
        XCTAssertEqual(page(), 2)
        text.swipeLeft()
        XCTAssertEqual(page(), 3)
        controls()
        capture("Controls")
        let rail = app.descendants(matching: .any)["pageRail"].firstMatch
        XCTAssertTrue(rail.waitForExistence(timeout: 4))
        let start = rail.coordinate(withNormalizedOffset: .init(dx: 0.35, dy: 0.5))
        let end = rail.coordinate(withNormalizedOffset: .init(dx: 0.95, dy: 0.5))
        end.tap()
        XCTAssertEqual(page(), 3)
        start.press(forDuration: 0.55, thenDragTo: end)
        let destination = page()
        XCTAssertGreaterThan(destination, 3)
        text.swipeRight()
        XCTAssertEqual(page(), destination - 1)
        XCTAssertFalse(app.buttons["readerMenu"].exists)
        controls()
        app.buttons["returnOrigin"].tap()
        XCTAssertEqual(page(), 1)
        controls()
        XCTAssertFalse(app.buttons["returnOrigin"].exists)
    }

    @MainActor func testAppearanceAndSearch() {
        app.buttons["resume"].tap()
        XCTAssertEqual(page(), 1)
        XCTAssertEqual(app.staticTexts["runningTitle"].label, "Северный маяк")
        openMenu("Темы и настройки")
        app.buttons["appearanceMode"].tap()
        app.buttons["Тёмное"].tap()
        app.buttons["customizeTheme"].tap()
        app.buttons["Шрифт"].firstMatch.tap()
        app.buttons["Palatino"].firstMatch.tap()
        app.buttons["Готово"].firstMatch.tap()
        capture("DarkStyle")
        app.buttons["Закрыть"].firstMatch.tap()
        XCTAssertFalse(app.buttons["readerMenu"].exists)
        capture("DarkReader")
        openMenu("Поиск по книге")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("пароход")
        let result = app.staticTexts["Мастерская"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 4))
        result.tap()
        XCTAssertGreaterThan(page(), 1)
        controls()
        app.buttons["returnOrigin"].tap()
        XCTAssertEqual(page(), 1)
    }

    @MainActor func testReadAndResume() {
        capture("Library")
        app.buttons["resume"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        controls()
        app.buttons["Закладка"].tap()
        openMenu("Оглавление", screenshot: true)
        let choice = app.staticTexts["Мастерская"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        capture("Contents")
        choice.tap()
        let chapterStart = page()
        XCTAssertGreaterThan(chapterStart, 1)
        openMenu("Темы и настройки")
        XCTAssertTrue(app.buttons["Крупнее"].waitForExistence(timeout: 5))
        app.buttons["Крупнее"].tap()
        app.buttons["Покой"].tap()
        app.buttons["Бумага"].tap()
        app.buttons["customizeTheme"].tap()
        app.buttons["Шрифт"].firstMatch.tap()
        app.buttons["Charter"].firstMatch.tap()
        XCTAssertTrue(app.sliders["Между строками"].waitForExistence(timeout: 5))
        app.sliders["Между строками"].adjust(toNormalizedSliderPosition: 0.6)
        capture("ThemeOptions")
        app.buttons["Готово"].firstMatch.tap()
        capture("Style")
        app.buttons["Закрыть"].firstMatch.tap()
        let finalPage = page()
        controls()
        app.buttons["В библиотеку"].tap()
        app.terminate()
        app.launch()
        app.buttons["resume"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertEqual(page(), finalPage)
        capture("Resume")
    }

    @MainActor private func selectWord(x: CGFloat, y: CGFloat) {
        text.coordinate(withNormalizedOffset: .init(dx: x, dy: y)).press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["Выделить"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["adjustHighlight"].exists)
    }

    @MainActor private func selectFirstPage(x: CGFloat, y: CGFloat) {
        app.buttons["resume"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        selectWord(x: x, y: y)
    }

    @MainActor private func showColors() {
        app.buttons["Выделить"].tap()
        XCTAssertTrue(app.buttons["Голубой"].waitForExistence(timeout: 5))
    }

    @MainActor private func dragHandle(_ id: String, x: CGFloat, y: CGFloat, hold: TimeInterval) {
        let knob = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(knob.waitForExistence(timeout: 3))
        let point = knob.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        let destination = text.coordinate(withNormalizedOffset: .init(dx: x, dy: y))
        point.press(forDuration: 0.15, thenDragTo: destination, withVelocity: .slow, thenHoldForDuration: hold)
    }

    @MainActor func testInlineTurn() {
        selectFirstPage(x: 0.3, y: 0.94)
        capture("InlineStart")
        dragHandle("inlineEnd", x: 0.78, y: 0.998, hold: 2.7)
        capture("InlineNext")
        XCTAssertEqual(page(), 2)
        XCTAssertFalse(app.buttons["applyRange"].exists)
        app.buttons["Заметка"].tap()
        let quote = app.staticTexts["noteQuote"]
        XCTAssertTrue(quote.waitForExistence(timeout: 4))
        XCTAssertTrue(quote.label.hasSuffix("знал наизусть"), quote.label)
        app.buttons["Закрыть"].firstMatch.tap()
    }

    @MainActor func testInlineBack() {
        app.buttons["resume"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        text.swipeLeft()
        XCTAssertEqual(page(), 2)
        selectWord(x: 0.55, y: 0.18)
        dragHandle("inlineStart", x: 0.08, y: 0.001, hold: 0.8)
        capture("InlineBack")
        XCTAssertEqual(page(), 1)
        app.buttons["Заметка"].tap()
        let quote = app.staticTexts["noteQuote"]
        XCTAssertTrue(quote.waitForExistence(timeout: 4))
        XCTAssertTrue(quote.label.hasPrefix("знал наизусть"), quote.label)
    }

    @MainActor func testInlineContinueAndEdit() {
        selectFirstPage(x: 0.3, y: 0.94)
        dragHandle("inlineEnd", x: 0.78, y: 0.998, hold: 0.8)
        XCTAssertEqual(page(), 2)
        dragHandle("inlineEnd", x: 0.58, y: 0.36, hold: 0.15)
        capture("InlineContinue")
        showColors()
        app.buttons["Мятный"].tap()
        XCTAssertFalse(app.buttons["Заметка"].exists)
        capture("InlineSaved")
        selectWord(x: 0.2, y: 0.035)
        XCTAssertTrue(app.buttons["Сохранить границы"].exists)
        dragHandle("inlineEnd", x: 0.58, y: 0.24, hold: 0.15)
        capture("InlineEdit")
        app.buttons["Сохранить границы"].tap()
        text.swipeRight()
        XCTAssertEqual(page(), 1)
        text.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.94)).tap()
        XCTAssertTrue(app.buttons["editSelectedNote"].waitForExistence(timeout: 4))
        app.buttons["editSelectedNote"].tap()
        let quote = app.staticTexts["noteQuote"]
        XCTAssertTrue(quote.waitForExistence(timeout: 4))
        XCTAssertTrue(quote.label.contains("знал наизусть"), quote.label)
        XCTAssertTrue(quote.label.contains("второго разряда"), quote.label)
        XCTAssertFalse(quote.label.contains("неба"), quote.label)
    }

    @MainActor func testInlineChapterAndShortHold() {
        app.buttons["resume"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        text.swipeLeft()
        selectWord(x: 0.30, y: 0.86)
        dragHandle("inlineEnd", x: 0.61, y: 0.998, hold: 0.3)
        XCTAssertEqual(page(), 2)
        dragHandle("inlineEnd", x: 0.92, y: 0.998, hold: 0.8)
        capture("InlineChapter")
        XCTAssertEqual(page(), 3)
        app.buttons["Заметка"].tap()
        let quote = app.staticTexts["noteQuote"]
        XCTAssertTrue(quote.waitForExistence(timeout: 4))
        XCTAssertTrue(quote.label.hasSuffix("стружкой.\n\nМастерская"), quote.label)
    }

    @MainActor func testPressDragAndCancel() {
        app.buttons["resume"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        let word = text.coordinate(withNormalizedOffset: .init(dx: 0.30, dy: 0.94))
        let edge = text.coordinate(withNormalizedOffset: .init(dx: 0.78, dy: 0.999))
        word.press(forDuration: 0.65, thenDragTo: edge, withVelocity: .slow, thenHoldForDuration: 1.65)
        XCTAssertEqual(page(), 2)
        showColors()
        app.buttons["К действиям"].tap()
        XCTAssertTrue(app.buttons["Заметка"].waitForExistence(timeout: 3))
        text.coordinate(withNormalizedOffset: .init(dx: 0.40, dy: 0.6)).tap()
        XCTAssertFalse(app.buttons["Выделить"].exists)
        XCTAssertEqual(page(), 2)
        controls()
        app.buttons["returnOrigin"].tap()
        XCTAssertEqual(page(), 1)
        openMenu("Оглавление")
        app.segmentedControls.buttons["Заметки"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Здесь будут заметки"].firstMatch.waitForExistence(timeout: 4))
    }

    @MainActor func testContinuousSelection() {
        app.buttons["resume"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        openMenu("Темы и настройки")
        app.buttons["readingMode"].tap()
        app.buttons["Прокрутка"].tap()
        app.buttons["Закрыть"].firstMatch.tap()
        text.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.92)).doubleTap()
        XCTAssertTrue(app.buttons["Выделить"].waitForExistence(timeout: 4))
        dragHandle("inlineEnd", x: 0.77, y: 0.998, hold: 1.25)
        capture("ContinuousSelection")
        app.buttons["Заметка"].tap()
        let quote = app.staticTexts["noteQuote"]
        XCTAssertTrue(quote.waitForExistence(timeout: 4))
        XCTAssertTrue(quote.label.contains("знал наизусть"), quote.label)
    }

    @MainActor private func savedNote(x: CGFloat, y: CGFloat, comment: String) -> XCUICoordinate {
        selectFirstPage(x: x, y: y)
        app.buttons["Заметка"].tap()
        let field = app.descendants(matching: .any)["noteInput"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.tap()
        field.typeText(comment)
        app.buttons["Мятный"].tap()
        app.buttons["saveNote"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 4))
        return text.coordinate(withNormalizedOffset: .init(dx: x, dy: y))
    }

    @MainActor private func checkEditorLayout() {
        let preview = app.scrollViews["quotePreview"]
        let field = app.descendants(matching: .any)["noteInput"].firstMatch
        let color = app.buttons["Мятный"]
        let bounds = app.buttons["editBounds"]
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["noteQuote"].exists)
        // The editor starts below the top of the book, with room to expand.
        XCTAssertGreaterThan(app.buttons["saveNote"].frame.minY, app.frame.height * 0.14)
        XCTAssertLessThan(app.buttons["saveNote"].frame.minY, app.frame.height * 0.27)
        XCTAssertLessThan(app.staticTexts["noteQuote"].frame.minX, app.frame.width * 0.2)
        XCTAssertTrue(color.isSelected)
        XCTAssertLessThan(preview.frame.maxY, field.frame.minY)
        XCTAssertLessThan(field.frame.maxY, color.frame.minY)
        // A floating sheet scales its contents slightly (94.776 pt on a 13 mini).
        XCTAssertGreaterThanOrEqual(field.frame.height.rounded(), 95)
        XCTAssertEqual(bounds.label, "Изменить границы")
        var left = app.frame.minX
        for item in ["Жёлтый", "Мятный", "Голубой", "Розовый", "Сиреневый", "editBounds"] {
            let button = app.buttons[item]
            let frame = button.frame
            XCTAssertTrue(button.isHittable, item)
            XCTAssertEqual(frame.midY, color.frame.midY, accuracy: 1)
            XCTAssertGreaterThanOrEqual(frame.minX, left - 0.5)
            XCTAssertGreaterThanOrEqual(frame.width, 44)
            XCTAssertGreaterThanOrEqual(frame.height, 44)
            left = frame.maxX
        }
        XCTAssertLessThanOrEqual(left, app.frame.maxX)
        XCTAssertLessThan(bounds.frame.maxY, app.buttons["noteDestination"].frame.minY)
    }

    @MainActor func testNoteOnPhone() {
        selectFirstPage(x: 0.34, y: 0.16)
        app.buttons["Заметка"].tap()
        let mint = app.buttons["Мятный"]
        XCTAssertTrue(mint.waitForExistence(timeout: 4))
        mint.tap()
        capture("EditorPortrait")
        checkEditorLayout()
        let quote = app.staticTexts["noteQuote"].label
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        device.orientation = .landscapeLeft
        let bounds = app.buttons["editBounds"]
        // The interface orientation changes before the sheet has finished resizing.
        let landscape = expectation(
            for: NSPredicate { _, _ in
                let frame = bounds.frame
                return frame.minX > self.app.frame.width * 0.65 && abs(frame.midY - mint.frame.midY) <= 1
                    && bounds.isHittable
            }, evaluatedWith: app)
        wait(for: [landscape], timeout: 5)
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        XCTAssertEqual(app.staticTexts["noteQuote"].label, quote)
        XCTAssertTrue(mint.isSelected)
        XCTAssertEqual(bounds.frame.midY, mint.frame.midY, accuracy: 1)
        XCTAssertLessThanOrEqual(bounds.frame.maxX, app.frame.maxX)
        capture("EditorLandscape", wholeScreen: true)
        bounds.tap()
        XCTAssertTrue(app.buttons["applyRange"].waitForExistence(timeout: 4))
    }

    @MainActor func testLongQuote() {
        app.buttons["resume"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        openMenu("Темы и настройки")
        app.buttons["appearanceMode"].tap()
        app.buttons["Тёмное"].tap()
        app.buttons["Закрыть"].firstMatch.tap()
        selectWord(x: 0.34, y: 0.16)
        dragHandle("inlineEnd", x: 0.7, y: 0.85, hold: 0.1)
        app.buttons["Заметка"].tap()
        let preview = app.scrollViews["quotePreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        XCTAssertGreaterThan(preview.frame.height, 156)
        let quote = app.staticTexts["noteQuote"]
        let field = app.descendants(matching: .any)["noteInput"].firstMatch
        XCTAssertGreaterThan(quote.label.count, 200)
        app.buttons["Сиреневый"].tap()
        XCTAssertTrue(app.buttons["Сиреневый"].isSelected)
        capture("LongQuote")
        let inputY = field.frame.minY
        let quoteY = quote.frame.minY
        preview.swipeUp()
        XCTAssertLessThan(quote.frame.minY, quoteY)
        XCTAssertEqual(field.frame.minY, inputY, accuracy: 1)
        app.buttons["Мятный"].tap()
        XCTAssertLessThan(quote.frame.minY, quoteY)
        checkEditorLayout()
        capture("LongQuoteEnd")
    }

    @MainActor func testQuickNote() {
        let comment = "Почему именно четверг? Здесь начинается история маяка."
        let saved = savedNote(x: 0.34, y: 0.16, comment: comment)
        saved.tap()
        let body = app.descendants(matching: .any)["notePreview"].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 4))
        capture("QuickNote")
        XCTAssertEqual(body.label, comment)
        XCTAssertFalse(app.buttons["saveNote"].exists)
        XCTAssertTrue(app.buttons["Мятный"].isSelected)
        XCTAssertTrue(app.otherElements["inlineStart"].exists)
        dragHandle("inlineEnd", x: 0.84, y: 0.27, hold: 0.1)
        XCTAssertTrue(app.buttons["Сохранить границы"].waitForExistence(timeout: 4))
        capture("QuickNoteEdit")
        body.swipeUp()
        XCTAssertTrue(app.buttons["editBounds"].waitForExistence(timeout: 4))
        let field = app.descendants(matching: .any)["noteInput"].firstMatch
        XCTAssertEqual(field.value as? String, comment)
        XCTAssertTrue(app.staticTexts["noteQuote"].label.contains("потому"))
        capture("NoteDetails")
        checkEditorLayout()
        let copy = app.buttons["copyNoteLink"]
        XCTAssertGreaterThan(copy.frame.midY, app.frame.height * 0.9)
        for action in ["shareNote", "deleteNote"] {
            let button = app.buttons[action]
            XCTAssertTrue(button.isHittable)
            XCTAssertEqual(button.frame.midY, copy.frame.midY, accuracy: 1)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        }
        let title = app.staticTexts["Заметка"].firstMatch
        let start = title.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.03)))
        XCTAssertLessThan(app.buttons["saveNote"].frame.minY, app.frame.height * 0.14)
        XCTAssertGreaterThan(copy.frame.midY, app.frame.height * 0.9)
        XCTAssertEqual(field.value as? String, comment)
        app.buttons["saveNote"].tap()
        saved.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 4))
        app.buttons["Розовый"].tap()
        saved.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Розовый"].isSelected)
        XCTAssertEqual(body.label, comment)
        body.swipeDown()
        XCTAssertTrue(body.waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.otherElements["inlineStart"].exists)
        controls()
        app.buttons["В библиотеку"].tap()
        app.tabBars.buttons["Заметки"].tap()
        let savedComments = app.staticTexts.matching(NSPredicate(format: "label == %@", comment))
        XCTAssertTrue(savedComments.firstMatch.waitForExistence(timeout: 4))
        XCTAssertEqual(savedComments.count, 1)
    }

    @MainActor func testCommentAndFooter() {
        let comment = "Паром\nПисьмо\nХлеб\nМаяк"
        let saved = savedNote(x: 0.34, y: 0.16, comment: comment)
        saved.doubleTap()
        let input = app.descendants(matching: .any)["noteInput"].firstMatch
        let copy = app.buttons["copyNoteLink"]
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        XCTAssertEqual(input.value as? String, comment)
        let top = input.frame.minY
        let footer = copy.frame.midY
        capture("FourLines")
        input.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.91)).tap()
        input.typeText("\nФинал")
        app.buttons["saveNote"].tap()
        saved.doubleTap()
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        XCTAssertEqual(input.value as? String, comment + "\nФинал")
        XCTAssertEqual(input.frame.minY, top, accuracy: 1)
        XCTAssertEqual(copy.frame.midY, footer, accuracy: 1)
        XCTAssertTrue(copy.isHittable)
    }

    @MainActor func testQuickColorAndDoubleTap() {
        selectFirstPage(x: 0.34, y: 0.16)
        showColors()
        app.buttons["Мятный"].tap()
        let saved = text.coordinate(withNormalizedOffset: .init(dx: 0.34, dy: 0.16))
        saved.tap()
        XCTAssertTrue(app.buttons["editSelectedNote"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.otherElements["inlineEnd"].exists)
        XCTAssertTrue(app.otherElements["inlineStart"].exists)
        dragHandle("inlineEnd", x: 0.84, y: 0.27, hold: 0.1)
        XCTAssertTrue(app.buttons["Сохранить границы"].waitForExistence(timeout: 4))
        app.buttons["Сиреневый"].tap()
        saved.doubleTap()
        XCTAssertTrue(app.buttons["editBounds"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["noteQuote"].label.contains("потому"))
        app.buttons["Закрыть"].firstMatch.tap()
        saved.tap()
        XCTAssertTrue(app.buttons["Сиреневый"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Сиреневый"].isSelected)
        XCTAssertFalse(app.buttons["Сохранить границы"].exists)
        dragHandle("inlineEnd", x: 0.60, y: 0.43, hold: 0.1)
        text.coordinate(withNormalizedOffset: .init(dx: 0.25, dy: 0.35)).doubleTap()
        XCTAssertTrue(app.buttons["editBounds"].waitForExistence(timeout: 4))
        let draft = app.staticTexts["noteQuote"].label
        app.buttons["Закрыть"].firstMatch.tap()
        saved.doubleTap()
        XCTAssertTrue(app.buttons["editBounds"].waitForExistence(timeout: 4))
        XCTAssertGreaterThan(draft.count, app.staticTexts["noteQuote"].label.count)
    }

    @MainActor func testQuickNoteAtBottom() {
        let saved = savedNote(x: 0.30, y: 0.94, comment: "Описание кабинета.")
        saved.tap()
        let body = app.descendants(matching: .any)["notePreview"].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 4))
        capture("QuickNoteBottom")
        XCTAssertLessThan(app.buttons["Мятный"].frame.maxY, app.otherElements["inlineStart"].frame.midY)
        dragHandle("inlineEnd", x: 0.78, y: 0.998, hold: 1.65)
        XCTAssertEqual(page(), 2)
        XCTAssertTrue(body.waitForExistence(timeout: 4))
        XCTAssertEqual(body.label, "Описание кабинета.")
        app.buttons["Сохранить границы"].tap()
        text.coordinate(withNormalizedOffset: .init(dx: 0.14, dy: 0.03)).tap()
        XCTAssertTrue(body.waitForExistence(timeout: 4))
        XCTAssertEqual(body.label, "Описание кабинета.")
        capture("QuickNoteNext")
        app.buttons["editSelectedNote"].tap()
        XCTAssertTrue(app.buttons["editBounds"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["noteQuote"].label.hasSuffix("знал наизусть"))
    }

    @MainActor func testColorAndEdit() throws {
        selectFirstPage(x: 0.34, y: 0.16)
        showColors()
        capture("Palette")
        app.buttons["Голубой"].tap()
        text.coordinate(withNormalizedOffset: .init(dx: 0.34, dy: 0.16)).tap()
        XCTAssertTrue(app.buttons["editSelectedNote"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Голубой"].isSelected)
        XCTAssertFalse(app.buttons["editBounds"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["notePreview"].firstMatch.exists)
        capture("QuickHighlight")
        app.buttons["editSelectedNote"].tap()
        XCTAssertTrue(app.buttons["editBounds"].waitForExistence(timeout: 5))
        let oldQuote = app.staticTexts["noteQuote"].label
        XCTAssertFalse(oldQuote.contains(" "), oldQuote)
        let field = app.descendants(matching: .any)["noteInput"].firstMatch
        field.tap()
        field.typeText("Важная деталь")
        app.buttons["editBounds"].tap()
        let right = app.buttons["Конец на слово вперёд"]
        XCTAssertTrue(right.waitForExistence(timeout: 5))
        right.tap()
        app.buttons["Начало на слово назад"].tap()
        // The note's palette can still be in the accessibility tree behind the range editor.
        let pink = app.buttons.matching(identifier: "Розовый").allElementsBoundByIndex
        try XCTUnwrap(pink.first(where: \.isHittable)).tap()
        app.buttons["applyRange"].tap()
        XCTAssertTrue(app.staticTexts["noteQuote"].waitForExistence(timeout: 4))
        XCTAssertEqual(field.value as? String, "Важная деталь")
        XCTAssertTrue(app.buttons["Розовый"].isSelected)
        let newQuote = app.staticTexts["noteQuote"].label
        XCTAssertTrue(newQuote.contains(oldQuote))
        XCTAssertEqual(newQuote.split(separator: " ").count, 3)
        XCTAssertGreaterThan(newQuote.count, oldQuote.count)
        app.buttons["saveNote"].tap()
        controls()
        app.buttons["В библиотеку"].tap()
        app.tabBars.buttons["Заметки"].tap()
        let updated = app.staticTexts.matching(NSPredicate(format: "label == %@", newQuote))
        XCTAssertTrue(updated.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", oldQuote)).count, 0)
    }

    @MainActor func testTwoPages() {
        selectFirstPage(x: 0.3, y: 0.94)
        app.buttons["quoteMore"].tap()
        app.buttons["adjustHighlight"].tap()
        let area = app.descendants(matching: .any)["selectionText"].firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 5))
        capture("StartEdge")
        area.coordinate(withNormalizedOffset: .init(dx: 0.54, dy: 0.77)).tap()
        capture("EndEdge")
        let message = app.staticTexts["rangePages"]
        XCTAssertEqual(message.label, "Страницы 1–2")
        app.buttons["Мятный"].tap()
        capture("Range")
        app.buttons["applyRange"].tap()
        XCTAssertEqual(page(), 1)
        capture("FirstPage")
        text.swipeLeft()
        XCTAssertEqual(page(), 2)
        capture("SecondPage")
        text.coordinate(withNormalizedOffset: .init(dx: 0.27, dy: 0.03)).tap()
        XCTAssertTrue(app.buttons["editSelectedNote"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.otherElements["inlineEnd"].exists)
        app.buttons["editSelectedNote"].tap()
        XCTAssertTrue(app.buttons["editBounds"].waitForExistence(timeout: 4))
        app.buttons["editBounds"].tap()
        XCTAssertTrue(message.waitForExistence(timeout: 4))
        XCTAssertEqual(message.label, "Страницы 1–2")
    }

    @MainActor func testDragEndAcrossPage() throws {
        // The size of the rendered word in the fixture depends on the device.
        try XCTSkipUnless(app.frame.size == CGSize(width: 402, height: 874))
        selectFirstPage(x: 0.3, y: 0.94)
        app.buttons["quoteMore"].tap()
        app.buttons["adjustHighlight"].tap()
        let area = app.descendants(matching: .any)["selectionText"].firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 5))
        let end = app.coordinate(withNormalizedOffset: .init(dx: 0.63, dy: 0.378))
        let destination = app.coordinate(withNormalizedOffset: .init(dx: 0.72, dy: 0.60))
        end.press(forDuration: 0.18, thenDragTo: destination)
        capture("DraggedRange")
        XCTAssertEqual(app.staticTexts["rangePages"].label, "Страницы 1–2")
        app.buttons["Отмена"].tap()
        XCTAssertEqual(page(), 1)
    }

    @MainActor func testCreateNote() {
        app.buttons["resume"].tap()
        XCTAssertTrue(app.textViews["chapterText"].waitForExistence(timeout: 5))
        let text = app.textViews["chapterText"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.coordinate(withNormalizedOffset: .init(dx: 0.34, dy: 0.16)).press(forDuration: 1.1)
        let note = app.descendants(matching: .any)["Заметка"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        capture("Selection")
        note.tap()
        let field = app.descendants(matching: .any)["noteInput"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Четверг")
        app.buttons["Мятный"].tap()
        app.buttons["noteDestination"].tap()
        let folder = app.buttons["Чтение"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        capture("Destinations")
        folder.tap()
        app.buttons["В эту папку"].tap()
        XCTAssertTrue(app.buttons["noteDestination"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["noteDestination"].label.contains("Северный маяк"))
        capture("Note")
        checkEditorLayout()
        XCTAssertLessThan(app.scrollViews["quotePreview"].frame.height, 80)
        app.buttons["saveNote"].tap()
        controls()
        app.buttons["В библиотеку"].tap()
        app.tabBars.buttons["Заметки"].tap()
        XCTAssertTrue(app.staticTexts["Четверг"].firstMatch.waitForExistence(timeout: 5))
        capture("Notebook")
        app.staticTexts["Четверг"].firstMatch.tap()
        XCTAssertTrue(app.textViews["chapterText"].waitForExistence(timeout: 5))
        capture("Return")
    }

    @MainActor func testChooseAppleNotes() {
        app.buttons["resume"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.coordinate(withNormalizedOffset: .init(dx: 0.34, dy: 0.16)).press(forDuration: 1.1)
        let note = app.descendants(matching: .any)["Заметка"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 4))
        note.tap()
        app.buttons["noteDestination"].tap()
        let manual = app.buttons["Выбрать в Apple Заметках"].firstMatch
        XCTAssertTrue(manual.waitForExistence(timeout: 4))
        manual.tap()
        let save = app.buttons["saveNote"]
        XCTAssertTrue(save.waitForExistence(timeout: 4))
        XCTAssertEqual(save.label, "Поделиться")
        save.tap()
        XCTAssertTrue(
            app.otherElements["ActivityListView"].firstMatch.waitForExistence(timeout: 3)
                || app.buttons["Копировать"].firstMatch.exists || app.buttons["Copy"].firstMatch.exists)
    }

    @MainActor func testAppleTransfer() {
        app.buttons["Импорт книги"].tap()
        let open = app.buttons["Из Apple Книг"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 4))
        open.tap()
        let book = app.buttons["transfer-adac7f42bcc3f3e84193bf31c1122c0cd108c6c460d5d45a4c42207e0256cea5"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        capture("AppleBooks")
        book.tap()
        let toggle = app.switches["importFinished"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 4))
        toggle.coordinate(withNormalizedOffset: .init(dx: 0.91, dy: 0.5)).tap()
        app.buttons["По %"].tap()
        capture("Transfer")
        let field = app.descendants(matching: .any)["importQuotes"].firstMatch
        field.tap()
        field.typeText("Book note")
        app.buttons["applyTransfer"].firstMatch.tap()
        let alert = app.alerts["Готово"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons.firstMatch.tap()
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        app.buttons["Закрыть"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["ПРОЧИТАНО"].waitForExistence(timeout: 4))
        app.tabBars.buttons["Заметки"].tap()
        XCTAssertTrue(app.staticTexts["Book note"].waitForExistence(timeout: 4))
    }

    @MainActor func testFinishedOnShelf() {
        let current = app.buttons["bookMenu-adac7f42bcc3f3e84193bf31c1122c0cd108c6c460d5d45a4c42207e0256cea5"]
        let other = app.buttons["bookMenu-5b605b3c80a64f30a98f583932c926588de02417455c31a8757a298bee063f69"]
        if app.buttons["Сетка"].exists { app.buttons["Сетка"].tap() }
        XCTAssertTrue(current.waitForExistence(timeout: 4))
        capture("Library")
        current.tap()
        let change = app.buttons["toggleFinished"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 4))
        XCTAssertEqual(change.label, "Пометить прочитанным")
        capture("BookMenu")
        change.tap()
        XCTAssertTrue(app.staticTexts["ПРОЧИТАНО"].waitForExistence(timeout: 4))
        other.tap()
        change.tap()
        capture("Finished")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["ПРОЧИТАНО"].waitForExistence(timeout: 6))
        app.buttons["Список"].tap()
        XCTAssertTrue(app.buttons["Сетка"].waitForExistence(timeout: 4))
        capture("FinishedList")
        other.tap()
        XCTAssertTrue(change.waitForExistence(timeout: 4))
        XCTAssertEqual(change.label, "Снять отметку «Прочитано»")
        change.tap()
        app.buttons["Сетка"].tap()
        current.tap()
        change.tap()
        XCTAssertTrue(app.staticTexts["ПРОЧИТАНО"].waitForNonExistence(timeout: 4))
        XCTAssertEqual(app.buttons["resume"].label, "Читать")
    }

    @MainActor func testSyncSettings() {
        app.tabBars.buttons["Настройки"].tap()
        app.buttons["configureSync"].tap()
        let service = app.descendants(matching: .any)["Apple Заметки"].firstMatch
        XCTAssertTrue(service.waitForExistence(timeout: 5))
        service.tap()
        capture("Sync")
        app.buttons["Готово"].firstMatch.tap()
        XCTAssertTrue(app.buttons["configureSync"].waitForExistence(timeout: 5))
        capture("Settings")
    }
}
