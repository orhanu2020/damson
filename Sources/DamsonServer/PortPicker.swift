import Foundation
import Darwin

/// Picks the port the web server listens on: the saved one if it is still free, otherwise one the system hands out.
public enum PortPicker {
    public static func choose(saved: Int?) -> Int {
        if let saved, saved > 0, saved < 65536, isFree(saved) { return saved }
        return freePort() ?? 0
    }

    /// True if 127.0.0.1:`port` can be bound right now.
    public static func isFree(_ port: Int) -> Bool { bindLoopback(port).map { close($0.fd); return true } ?? false }

    static func freePort() -> Int? {
        guard let (fd, port) = bindLoopback(0) else { return nil }
        close(fd)
        return port
    }

    private static func bindLoopback(_ port: Int) -> (fd: Int32, port: Int)? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, len) } }
        guard ok == 0 else { close(fd); return nil }
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        return (fd, Int(UInt16(bigEndian: addr.sin_port)))
    }
}
