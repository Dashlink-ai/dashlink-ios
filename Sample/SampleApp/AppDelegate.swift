import UIKit
import Dashlink

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    let status = UILabel()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Replace with a Dynamic Link key from Settings → API Keys (Type: Dynamic Link).
        DynamicLinks.configure(apiKey: "dlk_sdk_REPLACE_ME")
        DynamicLinks.shared.dynamicLinkHosts = ["yourbrand.dshl.in"]
        let window = UIWindow(frame: UIScreen.main.bounds)
        let root = UIViewController()
        root.view.backgroundColor = .systemBackground
        status.numberOfLines = 0
        status.translatesAutoresizingMaskIntoConstraints = false
        status.text = "Waiting for a Dynamic Link…"
        root.view.addSubview(status)
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: root.view.layoutMarginsGuide.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: root.view.layoutMarginsGuide.trailingAnchor),
            status.topAnchor.constraint(equalTo: root.view.safeAreaLayoutGuide.topAnchor, constant: 24),
        ])
        window.rootViewController = root
        window.makeKeyAndVisible()
        self.window = window

        DynamicLinks.shared.performDeferredCheckIfNeeded { [weak self] link, error in
            self?.render(prefix: "Deferred", link: link, error: error)
        }
        return true
    }

    func application(
        _ application: UIApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void
    ) -> Bool {
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = userActivity.webpageURL else {
            return false
        }
        DynamicLinks.shared.handleUniversalLink(url) { [weak self] link, error in
            self?.render(prefix: "App open", link: link, error: error)
        }
        return true
    }

    private func render(prefix: String, link: PendingDynamicLink?, error: Error?) {
        if let error {
            status.text = "\(prefix) failed: \(error.localizedDescription)"
            return
        }
        guard let link else {
            status.text = "\(prefix): nothing pending"
            return
        }
        status.text = """
        \(prefix)
        appUrl=\(link.appUrl?.absoluteString ?? "")
        clickId=\(link.clickId ?? "")
        isDeferred=\(link.isDeferred)
        matchType=\(link.matchType ?? "")
        outcome=\(link.outcome ?? "")
        """
    }
}
