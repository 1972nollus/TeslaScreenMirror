import Foundation
import Darwin

struct LocalAddress: Identifiable, Hashable {
    let interface: String
    let address: String

    var id: String { "\(interface)-\(address)" }
    var url: URL? { URL(string: "http://\(address):8080") }
}

enum NetworkInfo {
    static func privateIPv4Addresses() -> [LocalAddress] {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(pointer) }

        var result: [LocalAddress] = []
        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let item = current {
            let interface = item.pointee
            if let addressPointer = interface.ifa_addr,
               addressPointer.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let length = socklen_t(addressPointer.pointee.sa_len)
                if getnameinfo(addressPointer, length, &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let address = String(cString: hostname)
                    let name = String(cString: interface.ifa_name)
                    if isPrivate(address), name != "lo0" {
                        result.append(LocalAddress(interface: name, address: address))
                    }
                }
            }
            current = interface.ifa_next
        }

        return Array(Set(result)).sorted {
            priority($0.interface) < priority($1.interface)
        }
    }

    private static func isPrivate(_ address: String) -> Bool {
        let parts = address.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 10 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        return parts[0] == 172 && (16...31).contains(parts[1])
    }

    private static func priority(_ name: String) -> Int {
        if name == "en0" { return 0 }
        if name.hasPrefix("bridge") { return 1 }
        if name.hasPrefix("en") { return 2 }
        return 3
    }
}

