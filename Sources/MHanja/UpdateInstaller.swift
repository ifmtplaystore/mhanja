import AppKit
import Security

/// 새 버전 DMG를 받아 앱을 바꾸고 다시 실행한다.
/// 받은 앱이 지금 앱과 같은 인증서로 서명되어 있을 때만 바꾼다 (손쉬운 사용 권한도 그래서 유지된다).
enum UpdateInstaller {
    /// 지금 앱을 그 자리에서 바꿀 수 있는지 (DMG에서 바로 실행했거나 폴더에 쓸 권한이 없으면 못 바꾼다)
    static var canInstall: Bool {
        let app = Bundle.main.bundleURL
        let path = app.path
        guard !path.contains("/AppTranslocation/"), !path.hasPrefix("/Volumes/") else { return false }
        let fm = FileManager.default
        return fm.isWritableFile(atPath: app.deletingLastPathComponent().path) && fm.isWritableFile(atPath: path)
    }

    private static var progress: NSPanel?

    /// 실패하면 onFailure로 이유를 알린다 (호출한 쪽에서 DMG를 직접 받게 한다)
    static func install(from dmgURL: URL, version: String, onFailure: @escaping (String) -> Void) {
        showProgress(version)
        URLSession.shared.downloadTask(with: dmgURL) { file, response, error in
            var failure: String?
            do {
                guard let file, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw Failure("새 버전을 받지 못했습니다. 인터넷 연결을 확인해 주세요.")
                }
                try replaceApp(withAppIn: file)
            } catch let e as Failure {
                failure = e.message
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                progress?.close()
                progress = nil
                if let failure { onFailure(failure) } else { relaunch() }
            }
        }.resume()
    }

    private struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    // MARK: - 바꾸기 (백그라운드)

    private static func replaceApp(withAppIn dmg: URL) throws {
        let fm = FileManager.default
        let current = Bundle.main.bundleURL
        // 앱과 같은 볼륨의 임시 폴더: 마지막 교체를 파일 이동 한 번으로 끝낼 수 있다
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true)
        defer { try? fm.removeItem(at: work) }

        let mount = work.appendingPathComponent("mount")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        guard run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path]) else {
            throw Failure("받은 DMG를 열지 못했습니다.")
        }
        let staged = work.appendingPathComponent(current.lastPathComponent)
        let copied = run("/usr/bin/ditto", [mount.appendingPathComponent("MHanja.app").path, staged.path])
        _ = run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
        guard copied else { throw Failure("DMG에서 MHanja를 찾지 못했습니다.") }
        _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path])

        guard signedLikeMe(staged) else {
            throw Failure("받은 앱의 서명이 지금 앱과 달라 바꾸지 않았습니다.")
        }
        _ = try fm.replaceItemAt(current, withItemAt: staged)
    }

    /// 받은 앱이 지금 앱의 지정 요구 사항(같은 번들 ID·같은 인증서)을 만족하는지
    private static func signedLikeMe(_ app: URL) -> Bool {
        var me: SecCode?, meStatic: SecStaticCode?, requirement: SecRequirement?, staticCode: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &meStatic) == errSecSuccess, let meStatic,
              SecCodeCopyDesignatedRequirement(meStatic, [], &requirement) == errSecSuccess,
              SecStaticCodeCreateWithPath(app as CFURL, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(staticCode, flags, requirement) == errSecSuccess
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    // MARK: - 화면

    /// 이 앱이 끝나기를 기다렸다가 새 앱을 연다
    private static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"",
                       "sh", String(getpid()), Bundle.main.bundleURL.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    private static func showProgress(_ version: String) {
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "MHanja 업데이트"
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        let label = NSTextField(labelWithString: "MHanja \(version) 업데이트를 받아 설치하는 중…")
        let stack = NSStackView(views: [spinner, label])
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 24)
        panel.contentView = stack
        panel.setContentSize(stack.fittingSize)
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        progress = panel
    }
}
