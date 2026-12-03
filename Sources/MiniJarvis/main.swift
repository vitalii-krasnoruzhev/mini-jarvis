import AppKit
import SwiftUI

@MainActor final class CharacterSurface: NSView {
    var onClick: (() -> Void)?
    var onMenu: ((NSEvent) -> Void)?
    var onMove: (() -> Void)?
    private var startMouse = NSPoint.zero
    private var startOrigin = NSPoint.zero
    private var dragged = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { bounds.insetBy(dx: 12, dy: 10).contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation; startOrigin = window?.frame.origin ?? .zero; dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - startMouse.x; let dy = mouse.y - startMouse.y
        if hypot(dx, dy) > 4 { dragged = true }
        if dragged { window?.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)) }
    }
    override func mouseUp(with event: NSEvent) { if dragged { onMove?() } else { onClick?() } }
    override func rightMouseDown(with event: NSEvent) { onMenu?(event) }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}
final class CharacterPanel: NSPanel { override var canBecomeKey: Bool { false } }
final class ChatPanel: NSPanel { override var canBecomeKey: Bool { true }; override var canBecomeMain: Bool { true } }

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = ChatModel()
    private var character: CharacterPanel!
    private var chat: ChatPanel!
    private var settingsWindow: NSWindow?
    private var screenObserver: NSObjectProtocol?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        character = CharacterPanel(contentRect: NSRect(x: 0, y: 0, width: 96, height: 96), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        character.title = "Mini Jarvis — персонаж"; character.isOpaque = false; character.backgroundColor = .clear
        character.hasShadow = false; character.level = .floating; character.hidesOnDeactivate = false
        character.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let surface = CharacterSurface(frame: NSRect(x: 0, y: 0, width: 96, height: 96))
        let host = NSHostingView(rootView: PixelCharacter(model: model)); host.frame = surface.bounds; host.autoresizingMask = [.width, .height]
        surface.addSubview(host); surface.toolTip = "Нажмите: начать / завершить запись. Потяните: переместить. Правой кнопкой: меню."
        surface.setAccessibilityElement(true); surface.setAccessibilityRole(.button); surface.setAccessibilityLabel("Mini Jarvis: начать или завершить запись")
        surface.onClick = { [weak self] in self?.model.characterClick() }
        surface.onMove = { [weak self] in self?.constrainCharacter(save: true) }
        surface.onMenu = { [weak self] event in guard let self else { return }; NSMenu.popUpContextMenu(self.menu(), with: event, for: surface) }
        character.contentView = surface
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "characterX") != nil {
            character.setFrameOrigin(NSPoint(x: defaults.double(forKey: "characterX"), y: defaults.double(forKey: "characterY")))
        } else if let frame = NSScreen.main?.visibleFrame { character.setFrameOrigin(NSPoint(x: frame.maxX - 120, y: frame.minY + 36)) }
        constrainCharacter(save: false); character.orderFrontRegardless()
        chat = ChatPanel(contentRect: NSRect(x: 0, y: 0, width: 430, height: 620), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        chat.title = "Mini Jarvis"; chat.isReleasedWhenClosed = false; chat.level = .floating; chat.hidesOnDeactivate = false
        chat.minSize = NSSize(width: 380, height: 450)
        chat.contentView = NSHostingView(rootView: ChatView(model: model))
        model.showChat = { [weak self] in self?.showChat() }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.constrainCharacter(save: true) }
        }
        showChat()
        model.refreshIndex()
    }
    private func menu() -> NSMenu {
        let menu = NSMenu()
        var actions: [(String, Selector, String)] = [("Открыть чат", #selector(openChat), ""), ("Начать / завершить запись", #selector(toggleVoice), "")]
        actions.append(("Настройки…", #selector(openSettings), ""))
        actions.append(("Остановить ответ / запись", #selector(stop), "."))
        for (title, action, key) in actions { let entry = NSMenuItem(title: title, action: action, keyEquivalent: key); entry.target = self; menu.addItem(entry) }
        menu.addItem(.separator()); let quit = NSMenuItem(title: "Выйти из Mini Jarvis", action: #selector(quit), keyEquivalent: "q"); quit.target = self; menu.addItem(quit)
        return menu
    }
    @objc func openChat() { showChat() }
    @objc func toggleVoice() { model.characterClick() }
    @objc func openSettings() { showSettings() }
    @objc func stop() { model.cancel() }
    @objc func quit() { NSApp.terminate(nil) }
    func showChat() {
        if !chat.isVisible {
            let frame = (character.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 800)
            chat.setFrameOrigin(NSPoint(x: min(max(character.frame.midX - chat.frame.width, frame.minX), frame.maxX - chat.frame.width), y: min(max(character.frame.maxY + 8, frame.minY), frame.maxY - chat.frame.height)))
        }
        chat.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 470, height: 610), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Настройки Mini Jarvis"; window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(model: model)); window.center(); settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func constrainCharacter(save: Bool) {
        let screens = NSScreen.screens
        guard let screen = screens.max(by: { intersectionArea($0.visibleFrame, character.frame) < intersectionArea($1.visibleFrame, character.frame) }) else { return }
        let frame = screen.visibleFrame; var origin = character.frame.origin
        origin.x = min(max(origin.x, frame.minX), frame.maxX - 96); origin.y = min(max(origin.y, frame.minY), frame.maxY - 96)
        character.setFrameOrigin(origin)
        if save { UserDefaults.standard.set(origin.x, forKey: "characterX"); UserDefaults.standard.set(origin.y, forKey: "characterY") }
    }
    private func intersectionArea(_ a: NSRect, _ b: NSRect) -> CGFloat { let rect = a.intersection(b); return rect.isNull ? 0 : rect.width * rect.height }
    func applicationWillTerminate(_ notification: Notification) { model.cancel(); model.voice.shutDown(); if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showChat(); return true }
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
