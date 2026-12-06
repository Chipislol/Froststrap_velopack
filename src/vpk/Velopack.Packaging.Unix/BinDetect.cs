namespace Velopack.Packaging;

public class BinDetect
{
    private enum MagicMachO : uint
    {
        MH_MAGIC = 0xfeedface,
        MH_CIGAM = 0xcefaedfe,
        MH_MAGIC_64 = 0xfeedfacf,
        MH_CIGAM_64 = 0xcffaedfe,
        // https://developer.apple.com/documentation/kernel/fat_header/1558632-magic/
        // https://opensource.apple.com/source/file/file-80.40.2/file/magic/Magdir/cafebabe.auto.html
        FAT_MAGIC = 0xcafebabe,
        FAT_CIGAM = 0xbebafeca,
    }

    public static bool IsMachOImage(string filePath)
    {
        using (BinaryReader reader = new BinaryReader(File.OpenRead(filePath))) {
            if (reader.BaseStream.Length < 256) // Header size
                return false;

            uint magic = reader.ReadUInt32();
            return Enum.IsDefined(typeof(MagicMachO), magic);
        }
    }

    private const uint CPU_TYPE_X86_64 = 0x01000007;
    private const uint CPU_TYPE_ARM64 = 0x0100000C;

    /// <summary>
    /// The CPU architecture of a thin 64-bit Mach-O image, or <see cref="RuntimeCpu.Unknown"/> for
    /// universal (fat) binaries, other architectures and non-Mach-O files.
    /// </summary>
    public static RuntimeCpu GetMachOArchitecture(string filePath)
    {
        using BinaryReader reader = new BinaryReader(File.OpenRead(filePath));
        if (reader.BaseStream.Length < 8)
            return RuntimeCpu.Unknown;

        uint magic = reader.ReadUInt32();
        uint cpuType = reader.ReadUInt32();
        if (magic == (uint) MagicMachO.MH_CIGAM_64)
            cpuType = System.Buffers.Binary.BinaryPrimitives.ReverseEndianness(cpuType);
        else if (magic != (uint) MagicMachO.MH_MAGIC_64)
            return RuntimeCpu.Unknown;

        return cpuType switch {
            CPU_TYPE_X86_64 => RuntimeCpu.x64,
            CPU_TYPE_ARM64 => RuntimeCpu.arm64,
            _ => RuntimeCpu.Unknown,
        };
    }

    // First four bytes of valid ELF, as defined in https://github.com/torvalds/linux/blob/aae703b/include/uapi/linux/elf.h
    //    0x7f (DEL), 'E', 'L', 'F'
    private static ReadOnlySpan<byte> ElfMagic => "\u007f"u8 + "ELF"u8;

    public static bool IsElfImage(string filePath)
    {
        using FileStream fileStream = File.OpenRead(filePath);
        using BinaryReader reader = new(fileStream);

        if (reader.BaseStream.Length < 16) // EI_NIDENT = 16
        {
            return false;
        }

        byte[] eIdent = reader.ReadBytes(4);

        return
            eIdent[0] == ElfMagic[0] &&
            eIdent[1] == ElfMagic[1] &&
            eIdent[2] == ElfMagic[2] &&
            eIdent[3] == ElfMagic[3];
    }
}