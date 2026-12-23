import Foundation
import AppKit
import SnapPinCore

/// 应用内检查更新服务：直接查询 GitHub Releases 最新版本，无需第三方框架
@MainActor
final class UpdateCheckerService {
    static let shared = UpdateCheckerService()

    private let releasesAPIURL = URL(string: "https://api.github.com/repos/larryyssssssss/PeekatShot/releases/latest")!
    private let releasesPageURL = URL(string: "https://github.com/larryyssssssss/PeekatShot/releases/latest")!

    private init() {}

    struct GitHubRelease: Decodable {
        let tag_name: String
        let html_url: String
        let body: String?
        let assets: [Asset]?

        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
        }
    }

    func checkForUpdates(interactive: Bool = true) {
        let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"

        Task {
            do {
                var req = URLRequest(url: releasesAPIURL)
                req.timeoutInterval = 12
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                req.setValue("PeekatShot/\(currentVersion)", forHTTPHeaderField: "User-Agent")

                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let http = resp as? HTTPURLResponse else { return }

                if http.statusCode == 404 {
                    if interactive {
                        presentAlert(
                            title: L10n.t("You're up to date", zh: "当前已是最新版本"),
                            message: L10n.t(
                                "PeekatShot \(currentVersion) is currently the latest available version.",
                                zh: "当前运行的 PeekatShot \(currentVersion) 已是最新版本。"
                            ),
                            downloadURL: nil
                        )
                    }
                    return
                }

                guard (200...299).contains(http.statusCode) else {
                    if interactive {
                        presentAlert(
                            title: L10n.t("Could not check for updates", zh: "检查更新失败"),
                            message: L10n.t("GitHub returned HTTP \(http.statusCode). You can check Releases manually.", zh: "GitHub 返回状态码 \(http.statusCode)，可手动前往 Releases 查看。"),
                            downloadURL: releasesPageURL
                        )
                    }
                    return
                }

                let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
                let latestVersion = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))

                if isNewerVersion(latestVersion, than: currentVersion) {
                    let dmgAsset = release.assets?.first(where: { $0.name.hasSuffix(".dmg") })
                    let targetURL = URL(string: dmgAsset?.browser_download_url ?? release.html_url) ?? releasesPageURL
                    presentAlert(
                        title: L10n.t("PeekatShot \(latestVersion) is available", zh: "发现新版本 PeekatShot \(latestVersion)"),
                        message: L10n.t(
                            "You are currently on v\(currentVersion). Click below to download the latest macOS DMG installer.",
                            zh: "你当前版本为 v\(currentVersion)，点击下方按钮即可下载最新 macOS DMG 安装包。"
                        ),
                        downloadURL: targetURL
                    )
                } else if interactive {
                    presentAlert(
                        title: L10n.t("You're up to date", zh: "当前已是最新版本"),
                        message: L10n.t(
                            "PeekatShot v\(currentVersion) is the latest release.",
                            zh: "PeekatShot v\(currentVersion) 已是公开发布的最新版本。"
                        ),
                        downloadURL: nil
                    )
                }
            } catch {
                if interactive {
                    presentAlert(
                        title: L10n.t("Could not check for updates", zh: "检查更新失败"),
                        message: error.localizedDescription,
                        downloadURL: releasesPageURL
                    )
                }
            }
        }
    }

    private func isNewerVersion(_ latest: String, than current: String) -> Bool {
        let l = latest.split(separator: ".").compactMap { Int($0) }
        let c = current.split(separator: ".").compactMap { Int($0) }
        let count = max(l.count, c.count)
        for i in 0..<count {
            let lv = i < l.count ? l[i] : 0
            let cv = i < c.count ? c[i] : 0
            if lv != cv { return lv > cv }
        }
        return false
    }

    private func presentAlert(title: String, message: String, downloadURL: URL?) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        if downloadURL != nil {
            alert.addButton(withTitle: L10n.t("Download Update", zh: "下载更新"))
            alert.addButton(withTitle: L10n.t("Later", zh: "稍后"))
        } else {
            alert.addButton(withTitle: L10n.t("OK", zh: "好"))
        }
        let response = alert.runModal()
        if response == .alertFirstButtonReturn, let url = downloadURL {
            NSWorkspace.shared.open(url)
        }
    }
}
