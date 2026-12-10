import Foundation

/// Portable IEEE 754 binary16 (half-precision float) conversion helpers.
/// Works identically on x86_64 and arm64 (Swift's Float16 is unavailable on x86_64 macOS).
public enum HalfFloat {
    @inline(__always)
    public static func fromFloat(_ value: Float) -> UInt16 {
        let bits = value.bitPattern
        let sign = UInt16((bits >> 16) & 0x8000)
        let exp = Int((bits >> 23) & 0xFF) - 127
        let mantissa = bits & 0x007F_FFFF

        if exp == 128 {
            // Inf or NaN
            if mantissa == 0 {
                return sign | 0x7C00
            }
            return sign | 0x7E00 | UInt16((mantissa >> 13) & 0x03FF)
        }

        if exp > 15 {
            // Overflow to Inf
            return sign | 0x7C00
        }

        if exp < -14 {
            // Subnormal or zero
            let shift = -14 - exp
            if shift > 24 {
                return sign
            }
            let fullMantissa = mantissa | 0x0080_0000
            let halfMantissa = fullMantissa >> (shift + 13)
            return sign | UInt16(halfMantissa)
        }

        let halfExp = UInt16((exp + 15) << 10)
        let halfMantissa = UInt16((mantissa + 0x0000_1000) >> 13)
        if halfMantissa == 0x0400 {
            return sign | (halfExp + 0x0400)
        }
        return sign | halfExp | halfMantissa
    }

    @inline(__always)
    public static func toFloat(_ half: UInt16) -> Float {
        let sign = UInt32(half & 0x8000) << 16
        let exp = Int((half >> 10) & 0x1F)
        let mantissa = UInt32(half & 0x03FF)

        if exp == 0 {
            if mantissa == 0 {
                return Float(bitPattern: sign)
            }
            // Subnormal
            var m = mantissa
            var e: Int32 = -14
            while (m & 0x0400) == 0 {
                m <<= 1
                e -= 1
            }
            m &= 0x03FF
            let fExp = UInt32(e + 127) << 23
            return Float(bitPattern: sign | fExp | (m << 13))
        } else if exp == 31 {
            // Inf or NaN
            let fExp: UInt32 = 0xFF << 23
            return Float(bitPattern: sign | fExp | (mantissa << 13))
        }

        let fExp = UInt32(exp - 15 + 127) << 23
        return Float(bitPattern: sign | fExp | (mantissa << 13))
    }
}
