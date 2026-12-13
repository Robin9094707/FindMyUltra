import Foundation

func check(_ bytes: [UInt8], _ expected: String?) {
    precondition(FastPairModel.decode(Data(bytes)) == expected, "Unexpected model for \(bytes)")
}
check([0xF3, 0xB6, 0xAC], "F3B6AC")
check([0, 1, 2], "000102")
check([0, 0x37, 1, 2, 3, 0x18, 1], "010203")
check([0, 0x37, 1, 2, 3, 0x6B, 0, 1, 2, 3, 4, 5], "010203")
check([], nil)
check([0, 0x37, 1, 2, 3, 0x18], nil)
check([0, 0x37, 1, 2, 3, 0x6B, 0, 1], nil)
check([0, 0x40, 0, 0, 0, 0], nil)
check([0, 0x37, 1, 2, 3, 0x18, 1, 0], nil)
print("9 Fast Pair decoder checks passed")
