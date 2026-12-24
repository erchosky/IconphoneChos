//  Iconos — Copyright © 2026. Todos los derechos reservados.

import AppKit
import IconosCore
import SwiftUI

@main
struct IconosApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store: Store
    @State private var drag: Drag

    init() {
        let store = Store(demo: CommandLine.arguments.contains { $0.hasPrefix("--demo") },
                          demoDelay: CommandLine.arguments.contains("--demo-connect") ? 8 : 0)
        _store = State(initialValue: store)
        _drag = State(initialValue: Drag(store: store))
    }

    var body: some Scene {
        Window("IconphoneChos", id: "main") {
            ContentView()
                .environment(store)
                .environment(drag)
                .frame(minWidth: 900, minHeight: 600)
                .task { await start() }
                .dismissalConfirmationDialog("¿Cerrar sin aplicar los cambios?", shouldPresent: store.dirty) {
                    Button("Cerrar sin aplicar", role: .destructive) {}
                    Button("Cancelar", role: .cancel) {}
                } message: {
                    Text("Lo que has movido aún no está en el aparato y se perderá.")
                }
        }
        .defaultSize(width: 1280, height: 820)
        .commands { commands }
    }

    @CommandsBuilder private var commands: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button("Deshacer") { if let typing { typing.undoManager?.undo() } else { store.undo() } }.keyboardShortcut("z")
            Button("Rehacer") { if let typing { typing.undoManager?.redo() } else { store.redo() } }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .newItem) {
            Button("Nueva carpeta con la selección") { store.makeFolder(store.selected) }
                .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(!store.fitInFolder(store.selected))
            Button("Nueva página") { store.newPage() }.disabled(store.editor == nil)
            Divider()
            Button("Descartar cambios") { store.discard() }.disabled(!store.dirty || store.busy)
            Button("Volver a leer el aparato") { store.leavingChanges { await store.select(store.serial) } }.keyboardShortcut("r").disabled(store.busy)
            BackupMenu().environment(store).disabled(store.busy || store.editor == nil)
            Button("Compartir…") { store.sheet = .share }.disabled(store.editor == nil || store.busy)
            Button("Espacio que ocupan las apps…") { store.sheet = .space }.disabled(store.editor == nil || store.busy)
            Button("Aplicar al aparato…") { store.request = .apply }
                .keyboardShortcut(.return, modifiers: .command).disabled(!store.dirty || store.busy)
        }
        CommandGroup(after: .pasteboard) {
            Button("Buscar app…") { withAnimation(Motion.spring) { store.searching = true } }
                .keyboardShortcut("f").disabled(store.editor == nil)
        }
        CommandGroup(before: .toolbar) {
            Button(store.showLibrary ? "Ocultar Biblioteca" : "Mostrar Biblioteca") {
                withAnimation(Motion.spring) { store.showLibrary.toggle() }
            }
            .keyboardShortcut("b", modifiers: [.command, .option])
            ZoomButtons().environment(store)
            Divider()
        }
    }

    /// Si se está escribiendo un nombre, «Deshacer» es del texto y no de los iconos.
    private var typing: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    /// `--demo-ipad` abre el iPad de prueba y `--demo-connect` tarda en encontrar los aparatos. `ICONOS_SNAPSHOT=ruta.png` guarda una imagen de la
    /// ventana y sale (para revisar la interfaz sin permisos de pantalla). Va por variable de
    /// entorno porque macOS toma una ruta suelta en los argumentos por un archivo que abrir.
    private func start() async {
        await store.refresh()
        if CommandLine.arguments.contains("--demo-ipad") {
            await store.select("demo-ipad")
            store.showLibrary = true
        }
        guard let path = ProcessInfo.processInfo.environment["ICONOS_SNAPSHOT"] else { return }
        for _ in 0..<120 {
            try? await Task.sleep(for: .seconds(1))
            if !store.loadingIcons { break }
        }
        try? await Task.sleep(for: .seconds(1))
        if let view = NSApp.windows.first(where: \.isVisible)?.contentView,
           let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: path))
        }
        exit(0)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_: Notification) {
        NSApp.setActivationPolicy(.regular)  // también al ejecutar sin paquete .app
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }
}
