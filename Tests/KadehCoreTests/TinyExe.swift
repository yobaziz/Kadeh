import Foundation

/// Yalnızca verilen makine kodunu çalıştıran en küçük 64 bit Windows programı.
enum TinyExe {
    static let exit7: [UInt8] = [0xB8, 7, 0, 0, 0, 0xC3]            // mov eax, 7 ; ret
    static let crash: [UInt8] = [0x31, 0xC0, 0x89, 0x00, 0xC3]      // xor eax, eax ; mov [rax], eax

    static func write(_ code: [UInt8], to url: URL) throws {
        var d = Data()
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u64(_ v: UInt64) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func pad(to n: Int) { d.append(Data(count: n - d.count)) }

        u16(0x5A4D); pad(to: 0x3C); u32(0x40)                        // DOS başlığı
        u32(0x4550); u16(0x8664); u16(1); u32(0); u32(0); u32(0); u16(240); u16(0x22)
        u16(0x20B); u16(0); u32(0x200); u32(0); u32(0); u32(0x1000); u32(0x1000)
        u64(0x1_4000_0000); u32(0x1000); u32(0x200)
        u16(6); u16(0); u16(0); u16(0); u16(6); u16(0); u32(0)
        u32(0x2000); u32(0x200); u32(0); u16(3); u16(0x100)          // 3 = konsol programı
        u64(0x100000); u64(0x1000); u64(0x100000); u64(0x1000); u32(0); u32(16)
        for _ in 0..<16 { u64(0) }
        d.append(contentsOf: Array(".text\0\0\0".utf8))
        u32(UInt32(code.count)); u32(0x1000); u32(0x200); u32(0x200); u32(0); u32(0); u32(0); u32(0x6000_0020)
        pad(to: 0x200); d.append(contentsOf: code); pad(to: 0x400)
        try d.write(to: url)
    }
}
