import XCTest

final class Pruebas: XCTestCase {
    let app = XCUIApplication()
    let sistema = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    func foto(_ nombre: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = nombre
        a.lifetime = .keepAlways
        add(a)
    }

    func testRecorrido() {
        app.launchArguments = ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        for b in ["Allow Full Access", "Permitir acceso total"] where sistema.buttons[b].waitForExistence(timeout: 3) { sistema.buttons[b].tap() }

        let celdas = app.buttons.matching(NSPredicate(format: "label CONTAINS ' MB' OR label CONTAINS ' KB' OR label CONTAINS ' kB'"))
        XCTAssertTrue(celdas.firstMatch.waitForExistence(timeout: 40))
        sleep(2)
        let antes = celdas.count
        foto("1-galeria")

        celdas.element(boundBy: 0).tap()
        celdas.element(boundBy: 1).tap()
        sleep(1)
        foto("2-seleccion")

        app.buttons["Borrar"].tap()
        let si = sistema.alerts.buttons.element(boundBy: 1)
        XCTAssertTrue(si.waitForExistence(timeout: 10))
        foto("3-confirmar")
        si.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 15))
        foto("4-liberado")
        app.alerts.buttons["Vale"].tap()
        sleep(1)
        XCTAssertEqual(celdas.count, antes - 2)

        celdas.element(boundBy: 0).press(forDuration: 0.8)
        sleep(3)
        foto("5-visor")
        app.buttons["Cerrar"].tap()

        app.buttons["Ajustes"].tap()
        sleep(1)
        foto("6-ajustes")
        app.buttons["Conectar"].tap()
        sleep(12)
        foto("7-onedrive")
        app.buttons["Cerrar"].tap()
        sleep(1)
        app.switches.firstMatch.switches.firstMatch.tap()
        sleep(1)
        app.buttons["Listo"].tap()
        sleep(1)
        foto("8-sin-onedrive")
        XCTAssertFalse(app.buttons["Conectar OneDrive"].exists)
    }
}
