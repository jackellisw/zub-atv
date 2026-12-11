import SwiftUI

/// The marks at either end of the top bar: the signed-in user on the left, the app on the right.
/// They sit on the tab bar's own view, so they scroll away with it. tvOS's leading and trailing
/// accessory views would be the place, but the glass tab bar no longer draws them.
struct TopBarMarks: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme

    var body: some View {
        Installer(profile: ProfileMark(name: session.account.userName, image: avatar, color: theme.accent))
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }

    /// The user's picture on the server, when they have one.
    private var avatar: URL {
        var url = session.account.baseURL.appending(path: "Users/\(session.account.user.rawValue)/Images/Primary")
        url.append(queryItems: [URLQueryItem(name: "maxHeight", value: "120")])
        return url
    }

    private struct Installer: UIViewRepresentable {
        let profile: ProfileMark

        func makeUIView(context: Context) -> Hook { Hook() }

        func updateUIView(_ hook: Hook, context: Context) {
            hook.profile = profile
            hook.install()
        }
    }

    final class Hook: UIView {
        var profile: ProfileMark?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            install()
        }

        func install() {
            guard let profile, let bar = owningController?.tabBarController?.tabBar else { return }
            Marks.on(bar).update(profile: profile)
        }

        private var owningController: UIViewController? {
            sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
        }
    }

    /// The two hosted marks, kept on the tab bar so every section's hook updates the same pair.
    @MainActor
    private final class Marks {
        private let profile = UIHostingController(rootView: ProfileMark(name: "", image: nil, color: .clear))
        private let brand = UIHostingController(rootView: BrandMark())
        nonisolated(unsafe) private static var key = 0

        static func on(_ bar: UITabBar) -> Marks {
            if let marks = objc_getAssociatedObject(bar, &key) as? Marks { return marks }
            let marks = Marks(bar: bar)
            objc_setAssociatedObject(bar, &key, marks, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return marks
        }

        private init(bar: UITabBar) {
            for (host, leading) in [(profile as UIViewController, true), (brand, false)] {
                let view: UIView = host.view
                view.backgroundColor = .clear
                view.isUserInteractionEnabled = false
                view.translatesAutoresizingMaskIntoConstraints = false
                bar.addSubview(view)
                NSLayoutConstraint.activate([
                    leading
                        ? view.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 80)
                        : view.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -80),
                    view.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
                ])
            }
        }

        func update(profile mark: ProfileMark) {
            if profile.rootView != mark { profile.rootView = mark }
        }
    }
}

/// The signed-in user: their picture on the server, else their initial on the look's accent.
struct ProfileMark: View, Equatable {
    let name: String
    let image: URL?
    let color: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            shape.fill(color.gradient)
            Text(name.prefix(1).uppercased())
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            AsyncImage(url: image) { phase in
                if let picture = phase.image { picture.resizable().scaledToFill() }
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(shape)
    }
}

/// The app's mark, the letters of its icon in its magenta.
private struct BrandMark: View {
    var body: some View {
        Text("ZA")
            .font(.system(size: 46, weight: .black))
            .fontWidth(.condensed)
            .foregroundStyle(Color(red: 0.753, green: 0.149, blue: 0.827))
    }
}
