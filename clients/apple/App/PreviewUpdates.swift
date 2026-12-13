#if os(iOS)
    import CryptoKit
    import Foundation

    // An unsigned iOS preview cannot install a replacement for itself.
    enum PreviewUpdates {
        static let release = URL(string: "https://github.com/vikas-kukreti/camber-app/releases/latest")!
        static let installed = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
        private struct Envelope: Decodable {
            let payload: Data
            let signature: Data
        }
        private struct Release: Decodable { let build: Int }

        @MainActor
        static func check() async {
            let defaults = UserDefaults.standard
            let now = Date.now.timeIntervalSince1970
            guard !(0..<86400).contains(now - defaults.double(forKey: "previewChecked")) else { return }
            defaults.set(now, forKey: "previewChecked")
            do {
                let url = release.appendingPathComponent("download/updates.json")
                let (data, _) = try await URLSession.shared.data(
                    for: URLRequest(url: url, timeoutInterval: 15))
                let envelope = try JSONDecoder().decode(Envelope.self, from: data)
                let key = try P256.Signing.PublicKey(
                    derRepresentation: Data(
                        base64Encoded:
                            "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEAa3v3qsS8Bk9asqKG4NGG9wjSaezfEn5L/+ISfvigCBlq8lm2Vbl4CVCsiIYV9U4/hufs8OUke5dv1m19Kr9ow=="
                    )!)
                let signature = try P256.Signing.ECDSASignature(derRepresentation: envelope.signature)
                guard key.isValidSignature(signature, for: envelope.payload) else { return }
                let next = try JSONDecoder().decode(Release.self, from: envelope.payload)
                defaults.set(next.build, forKey: "previewBuild")
            } catch {
                // Keep the planner available offline. Try again at the next daily check.
            }
        }
    }
#endif
