import Carbon

/// 입력 언어 전환 키: 윈도우의 한/영 키처럼 한글과 다른 입력 소스(ABC 등)를 오간다.
enum InputSourceSwitcher {
    /// 한글로 바꾸기 직전에 쓰던 입력 소스 ID (다시 누르면 그리로 돌아간다)
    private static var lastOtherID: String?

    static func toggle() {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
        if isKorean(current) {
            let target = lastOtherID.flatMap { id in selectable().first { self.id($0) == id } }
                ?? TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue()
            if let target { TISSelectInputSource(target) }
        } else {
            let sources = selectable().filter(isKorean)
            // 두벌식을 먼저 고른다 (MHanja의 한자·특수문자 입력은 두벌식에서 동작)
            guard let korean = sources.first(where: { id($0).lowercased().contains("2set") }) ?? sources.first else {
                NSLog("MHanja: 켜져 있는 한글 입력 소스가 없습니다")
                return
            }
            lastOtherID = id(current)
            TISSelectInputSource(korean)
        }
    }

    private static func selectable() -> [TISInputSource] {
        let filter = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
            kTISPropertyInputSourceIsSelectCapable as String: true,
        ] as CFDictionary
        return TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    }

    private static func id(_ source: TISInputSource) -> String {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "" }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }

    private static func isKorean(_ source: TISInputSource) -> Bool {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return false }
        let languages = Unmanaged<CFArray>.fromOpaque(ptr).takeUnretainedValue() as? [String] ?? []
        return languages.first == "ko"
    }
}
