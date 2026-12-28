import Foundation

/// Yalnızca verilen makine kodunu çalıştıran en küçük 64 bit Windows programı.
enum TinyExe {
    static let exit7: [UInt8] = [0xB8, 7, 0, 0, 0, 0xC3]            // mov eax, 7 ; ret
    static let crash: [UInt8] = [0x31, 0xC0, 0x89, 0x00, 0xC3]      // xor eax, eax ; mov [rax], eax

    /// sub rsp, 28h ; call [0x1160] ; add rsp, 28h ; ret: içe aktarılan işlevi çağırır.
    static let callImport: [UInt8] = [0x48, 0x83, 0xEC, 0x28, 0xFF, 0x15, 0x56, 0x01, 0, 0, 0x48, 0x83, 0xC4, 0x28, 0xC3]

    /// `importing`: programın istediği dosya ve işlev.
    static func write(_ code: [UInt8], importing wanted: (dll: String, function: String)? = nil, to url: URL) throws {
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
        for i in 0..<16 { if i == 1, wanted != nil { u32(0x1100); u32(40) } else { u64(0) } }
        d.append(contentsOf: Array(".text\0\0\0".utf8))
        u32(wanted == nil ? UInt32(code.count) : 0x200); u32(0x1000); u32(0x200); u32(0x200); u32(0); u32(0); u32(0); u32(0x6000_0020)
        pad(to: 0x200); d.append(contentsOf: code)
        if let wanted {
            pad(to: 0x300); u32(0x1140); u32(0); u32(0); u32(0x1180); u32(0x1160)
            for table in [0x340, 0x360] { pad(to: table); u64(0x11A0) }
            pad(to: 0x380); d.append(contentsOf: Array(wanted.dll.utf8))
            pad(to: 0x3A0); u16(0); d.append(contentsOf: Array(wanted.function.utf8))
        }
        pad(to: 0x400)
        try d.write(to: url)
    }
}
