import Foundation
import Darwin

/// Local IPv4 interfaces (used by auto-find to scan the Wi-Fi subnet for the drone).
enum NetworkInterfaces {
    struct IPv4: Equatable {
        let name: String
        let address: String
        let netmask: String
    }

    static func ipv4() -> [IPv4] {
        var result: [IPv4] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            let flags = Int32(ifa.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET),
                  let mask = ifa.pointee.ifa_netmask else { continue }
            guard let a = string(addr), let m = string(mask) else { continue }
            result.append(IPv4(name: String(cString: ifa.pointee.ifa_name), address: a, netmask: m))
        }
        return result
    }

    /// Hosts to probe: every address on the Wi-Fi (en*) private subnets, Wi-Fi first.
    static func candidateHosts(excluding: String) -> [String] {
        let interfaces = ipv4()
            .filter { $0.name.hasPrefix("en") && SubnetScan.isPrivate($0.address) }
            .sorted { $0.name < $1.name }
        var seen = Set<String>([excluding])
        var out: [String] = []
        for i in interfaces {
            for h in SubnetScan.hosts(ip: i.address, netmask: i.netmask) where !seen.contains(h) {
                seen.insert(h)
                out.append(h)
            }
        }
        return out
    }

    private static func string(_ sa: UnsafeMutablePointer<sockaddr>) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        let ok: Bool = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
            var a = sin.pointee.sin_addr
            return inet_ntop(AF_INET, &a, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil
        }
        return ok ? String(cString: buffer) : nil
    }

    static func string(from sin: sockaddr_in) -> String {
        var a = sin.sin_addr
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &a, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return "" }
        return String(cString: buffer)
    }
}
