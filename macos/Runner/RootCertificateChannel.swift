import CryptoKit
import FlutterMacOS
import Security

/// The certificates added to this Mac as trusted, beside the ones macOS comes with.
enum RootCertificateChannel {
    private static let domains: [SecTrustSettingsDomain] = [.user, .admin]

    static func register(with messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(
            name: "com.follow.clash/root_certificates",
            binaryMessenger: messenger
        )
        channel.setMethodCallHandler { call, result in
            let arguments = call.arguments as? [String: Any]
            let work: () -> Any
            switch (call.method, arguments?["id"] as? String, arguments?["shared"] as? Bool) {
            case ("read", _, _):
                work = read
            case let ("remove", id?, shared?):
                work = { remove(id, from: shared ? .admin : .user) }
            default:
                result(FlutterMethodNotImplemented)
                return
            }
            // Removing one waits for the password.
            DispatchQueue.global(qos: .userInitiated).async {
                let answer = work()
                DispatchQueue.main.async { result(answer) }
            }
        }
    }

    static func read() -> [[String: Any]] {
        domains.flatMap { domain in
            certificates(in: domain).compactMap { certificate in
                guard let isForWeb = isTrustedForWeb(certificate, in: domain) else { return nil }
                return [
                    "id": fingerprint(of: certificate),
                    "name": SecCertificateCopySubjectSummary(certificate) as String? ?? "",
                    "web": isForWeb,
                    "shared": domain == .admin,
                ].merging(details(of: certificate)) { first, _ in first }
            }
        }
    }

    /// Whether the person let it happen.
    private static func remove(_ id: String, from domain: SecTrustSettingsDomain) -> Any {
        guard let certificate = certificates(in: domain).first(where: { fingerprint(of: $0) == id }) else {
            return true
        }
        let status = SecTrustSettingsRemoveTrustSettings(certificate, domain)
        if status == errAuthorizationCanceled || status == errSecUserCanceled {
            return false
        }
        guard status == errSecSuccess else {
            let message = SecCopyErrorMessageString(status, nil) as String?
            return FlutterError(code: "\(status)", message: message, details: nil)
        }
        // Without its trust it does no harm, so one that stays behind is no failure; one with a
        // private key is somebody's own identity.
        var identity: SecIdentity?
        if SecIdentityCreateWithCertificate(nil, certificate, &identity) != errSecSuccess {
            SecItemDelete([
                kSecClass: kSecClassCertificate,
                kSecMatchItemList: [certificate],
            ] as CFDictionary)
        }
        return true
    }

    private static func certificates(in domain: SecTrustSettingsDomain) -> [SecCertificate] {
        var found: CFArray?
        guard SecTrustSettingsCopyCertificates(domain, &found) == errSecSuccess else { return [] }
        return found as? [SecCertificate] ?? []
    }

    /// Nil for one that is distrusted. Joining a Wi-Fi network that signs people in leaves
    /// certificates trusted for that alone.
    private static func isTrustedForWeb(_ certificate: SecCertificate, in domain: SecTrustSettingsDomain) -> Bool? {
        var found: CFArray?
        guard SecTrustSettingsCopyTrustSettings(certificate, domain, &found) == errSecSuccess else { return nil }
        let settings = found as? [[String: Any]] ?? []
        if settings.isEmpty {
            return true
        }
        let trusting = settings.filter { setting in
            let answer = (setting[kSecTrustSettingsResult as String] as? NSNumber)?.uint32Value
            return answer.map {
                [SecTrustSettingsResult.trustRoot.rawValue, SecTrustSettingsResult.trustAsRoot.rawValue].contains($0)
            } ?? true
        }
        return trusting.isEmpty ? nil : trusting.contains { setting in
            guard let policy = setting[kSecTrustSettingsPolicy as String] else { return true }
            let properties = SecPolicyCopyProperties(policy as! SecPolicy) as? [String: Any]
            return properties?[kSecPolicyOid as String] as? String == kSecPolicyAppleSSL as String
        }
    }

    /// Who it says it belongs to, and until when it counts.
    private static func details(of certificate: SecCertificate) -> [String: Any] {
        let keys = [kSecOIDX509V1SubjectName, kSecOIDX509V1ValidityNotAfter]
        let values = SecCertificateCopyValues(certificate, keys as CFArray, nil) as? [CFString: [CFString: Any]] ?? [:]
        let subject = values[kSecOIDX509V1SubjectName]?[kSecPropertyKeyValue] as? [[CFString: Any]] ?? []
        func part(_ oid: CFString) -> String? {
            subject.first { $0[kSecPropertyKeyLabel] as? String == oid as String }?[kSecPropertyKeyValue] as? String
        }
        var details: [String: Any] = [:]
        details["organization"] = part(kSecOIDOrganizationName)
        details["country"] = part(kSecOIDCountryName)
        if let end = values[kSecOIDX509V1ValidityNotAfter]?[kSecPropertyKeyValue] as? NSNumber {
            let date = Date(timeIntervalSinceReferenceDate: end.doubleValue)
            details["until"] = ISO8601DateFormatter.string(from: date, timeZone: TimeZone(secondsFromGMT: 0)!, formatOptions: .withFullDate)
        }
        return details
    }

    private static func fingerprint(of certificate: SecCertificate) -> String {
        SHA256.hash(data: SecCertificateCopyData(certificate) as Data).map { String(format: "%02X", $0) }.joined()
    }
}
