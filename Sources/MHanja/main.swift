import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let monitor = KeyMonitor()
    private let updater = UpdateChecker()
    private var statusItem: NSStatusItem!
    private var permissionTimer: Timer?
    private let defaults = UserDefaults.standard
    private var running = false
    private var triggerID = "rightOption"   // 미리 정한 키의 id 또는 "custom"
    private var customTrigger: Trigger?
    private var languageKeyID = "none"      // "none", 미리 정한 키의 id 또는 "custom"
    private var customLanguageKey: Trigger?

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitor.enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        triggerID = defaults.string(forKey: "trigger") ?? "rightOption"
        customTrigger = Trigger(dictionary: defaults.dictionary(forKey: "customTrigger"))
        languageKeyID = defaults.string(forKey: "languageKey") ?? "none"
        customLanguageKey = Trigger(dictionary: defaults.dictionary(forKey: "customLanguageKey"))
        applyTrigger()
        applyLanguageKey()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = MenuBarIcon.image
        rebuildMenu()
        updater.start()
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        NSLog("MHanja: 손쉬운 사용 권한 = \(trusted)")
        if trusted, startMonitor() { return }
        // 권한이 허용될 때까지 기다렸다가 시작
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            guard let self, AXIsProcessTrusted(), self.startMonitor() else { return }
            t.invalidate()
        }
        rebuildMenu()
    }

    private func startMonitor() -> Bool {
        running = monitor.start()
        NSLog("MHanja: 키 감시 시작 = \(running)")
        rebuildMenu()
        return running
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        if !AXIsProcessTrusted() {
            menu.addItem(item("⚠️ 손쉬운 사용 권한 필요…", #selector(openAccessibility)))
            menu.addItem(.separator())
        } else if !running {
            menu.addItem(item("⚠️ 키 감시 시작 실패 — 앱을 다시 실행하세요", #selector(openAccessibility)))
            menu.addItem(.separator())
        }

        let toggle = item("사용", #selector(toggleEnabled))
        toggle.state = monitor.enabled ? .on : .off
        menu.addItem(toggle)

        let triggerMenu = NSMenu()
        for preset in Trigger.presets {
            let it = item(preset.trigger.title, #selector(selectTrigger(_:)))
            it.representedObject = preset.id
            it.state = triggerID == preset.id ? .on : .off
            triggerMenu.addItem(it)
        }
        triggerMenu.addItem(.separator())
        let custom = item(customTrigger.map { "사용자 정의: \($0.title)…" } ?? "사용자 정의…", #selector(customizeTrigger))
        custom.state = triggerID == "custom" ? .on : .off
        triggerMenu.addItem(custom)
        let triggerItem = NSMenuItem(title: TriggerRecorder.Purpose.trigger.name, action: nil, keyEquivalent: "")
        triggerItem.submenu = triggerMenu
        menu.addItem(triggerItem)

        let languageMenu = NSMenu()
        let none = item("사용 안 함", #selector(selectLanguageKey(_:)))
        none.representedObject = "none"
        none.state = languageKeyID == "none" ? .on : .off
        languageMenu.addItem(none)
        languageMenu.addItem(.separator())
        for preset in Trigger.presets {
            let it = item(preset.trigger.title, #selector(selectLanguageKey(_:)))
            it.representedObject = preset.id
            it.state = languageKeyID == preset.id ? .on : .off
            languageMenu.addItem(it)
        }
        languageMenu.addItem(.separator())
        let customLanguage = item(customLanguageKey.map { "사용자 정의: \($0.title)…" } ?? "사용자 정의…",
                                  #selector(customizeLanguageKey))
        customLanguage.state = languageKeyID == "custom" ? .on : .off
        languageMenu.addItem(customLanguage)
        let languageItem = NSMenuItem(title: TriggerRecorder.Purpose.languageSwitch.name, action: nil, keyEquivalent: "")
        languageItem.submenu = languageMenu
        menu.addItem(languageItem)

        let login = item("로그인 시 실행", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        let autoUpdate = item("자동으로 업데이트 확인", #selector(toggleAutoUpdate))
        autoUpdate.state = updater.automatic ? .on : .off
        menu.addItem(autoUpdate)

        menu.addItem(.separator())
        menu.addItem(item("업데이트 확인…", #selector(checkForUpdates)))
        menu.addItem(item("정보…", #selector(showAbout)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
        it.target = self
        return it
    }

    @objc private func toggleEnabled() {
        monitor.enabled.toggle()
        defaults.set(monitor.enabled, forKey: "enabled")
        rebuildMenu()
    }

    @objc private func selectTrigger(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        choose(Trigger.presets.first { $0.id == id }?.trigger, for: .trigger)
    }

    @objc private func selectLanguageKey(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        choose(Trigger.presets.first { $0.id == id }?.trigger, for: .languageSwitch)
    }

    @objc private func customizeTrigger() {
        customize(.trigger, initial: customTrigger)
    }

    @objc private func customizeLanguageKey() {
        customize(.languageSwitch, initial: customLanguageKey)
    }

    private func customize(_ purpose: TriggerRecorder.Purpose, initial: Trigger?) {
        monitor.suspended = true
        let other = purpose.other
        let reserved = key(for: other).map { (trigger: $0, name: other.name) }
        TriggerRecorder.show(purpose, initial: initial, reserved: reserved, onSave: { [weak self] key in
            // 기록 창이 닫힌 다음에 (필요하면 충돌 창을 띄우고) 적용한다
            DispatchQueue.main.async { self?.choose(key, for: purpose) }
        }, onClose: { [weak self] in
            self?.monitor.suspended = false
        })
    }

    private func key(for purpose: TriggerRecorder.Purpose) -> Trigger? {
        purpose == .trigger ? monitor.trigger : monitor.languageKey
    }

    /// 키를 정한다 (nil은 입력 언어 전환 키 사용 안 함).
    /// 다른 쪽 키와 같으면 다른 쪽을 무엇으로 바꿀지 묻고, 취소하면 아무것도 바꾸지 않는다.
    private func choose(_ key: Trigger?, for purpose: TriggerRecorder.Purpose) {
        let other = purpose.other
        if let key, key == self.key(for: other) {
            var options: [Trigger?] = []
            if let previous = self.key(for: purpose) { options.append(previous) } // 서로 맞바꾸기
            for preset in Trigger.presets where preset.trigger != key && !options.contains(preset.trigger) {
                options.append(preset.trigger)
            }
            if other == .languageSwitch { options.append(nil) }
            guard let picked = askReplacement(key, of: other, options: options, swap: self.key(for: purpose) != nil) else { return }
            store(picked, for: other)
        }
        store(key, for: purpose)
        applyTrigger()
        applyLanguageKey()
        rebuildMenu()
    }

    /// 겹친 쪽 키를 무엇으로 바꿀지 추천 목록에서 고르게 한다. 취소하면 nil.
    private func askReplacement(_ key: Trigger, of other: TriggerRecorder.Purpose, options: [Trigger?], swap: Bool) -> Trigger?? {
        let alert = NSAlert()
        alert.messageText = "\(key.title) 키는 이미 \(other.name)로 쓰고 있습니다"
        alert.informativeText = "\(other.other.name)와 \(other.name)는 같은 키로 정할 수 없습니다. "
            + "\(other.name)를 무엇으로 바꿀까요?"
        alert.addButton(withTitle: "바꾸기")
        alert.addButton(withTitle: "취소")

        let radios = options.enumerated().map { index, option -> NSButton in
            var title = "\(other.name): " + (option?.title ?? "사용 안 함")
            if index == 0 && swap { title = "서로 맞바꾸기 — " + title }
            if index == 0 { title += " (추천)" }
            let radio = NSButton(radioButtonWithTitle: title, target: self, action: #selector(radioChanged(_:)))
            radio.state = index == 0 ? .on : .off
            return radio
        }
        let stack = NSStackView(views: radios)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.frame.size = stack.fittingSize
        alert.accessoryView = stack

        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn,
              let index = radios.firstIndex(where: { $0.state == .on }) else { return nil }
        return .some(options[index])
    }

    @objc private func radioChanged(_ sender: NSButton) {} // 같은 action을 가진 라디오 버튼끼리 묶인다

    /// 미리 정한 키면 그 id로, 아니면 사용자 정의로 저장한다
    private func store(_ key: Trigger?, for purpose: TriggerRecorder.Purpose) {
        let id = key.map { k in Trigger.presets.first { $0.trigger == k }?.id ?? "custom" } ?? "none"
        switch purpose {
        case .trigger:
            triggerID = id
            if id == "custom", let key { customTrigger = key; defaults.set(key.dictionary, forKey: "customTrigger") }
            defaults.set(id, forKey: "trigger")
        case .languageSwitch:
            languageKeyID = id
            if id == "custom", let key { customLanguageKey = key; defaults.set(key.dictionary, forKey: "customLanguageKey") }
            defaults.set(id, forKey: "languageKey")
        }
    }

    private func applyTrigger() {
        let preset = Trigger.presets.first { $0.id == triggerID }?.trigger
        monitor.trigger = (triggerID == "custom" ? customTrigger : preset) ?? .rightOption
    }

    private func applyLanguageKey() {
        let preset = Trigger.presets.first { $0.id == languageKeyID }?.trigger
        let key = languageKeyID == "custom" ? customLanguageKey : preset
        // 특수문자/한자 선택키와 같아졌으면 (예: 예전 설정) 그쪽을 우선한다
        monitor.languageKey = key == monitor.trigger ? nil : key
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("로그인 항목 설정 실패: \(error)")
        }
        rebuildMenu()
    }

    @objc private func toggleAutoUpdate() {
        updater.automatic.toggle()
        rebuildMenu()
    }

    @objc private func checkForUpdates() {
        updater.check(userInitiated: true)
    }

    @objc private func showAbout() {
        AboutPanel.show()
    }

    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
