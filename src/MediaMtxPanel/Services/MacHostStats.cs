using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;

namespace MediaMtxPanel.Services;

/// <summary>
/// Host statistics of the Mac the panel runs on (macOS has no /proc): CPU ticks and memory from the Mach
/// host statistics, load, memory size and boot time from sysctl, network bytes from the interfaces.
/// </summary>
[SupportedOSPlatform("macos")]
internal static class MacHostStats
{
    private const string LibSystem = "/usr/lib/libSystem.dylib";
    private const int HostCpuLoadInfo = 3;     // HOST_CPU_LOAD_INFO: user, system, idle, nice ticks
    private const int HostVmInfo64 = 4;        // HOST_VM_INFO64: vm_statistics64
    private const int VmInfo64Count = 38;      // sizeof(vm_statistics64) / sizeof(integer_t)

    public sealed record Sample(
        double CpuBusy, double CpuTotal, int Cores, double? Load1, ulong? MemTotal, ulong? MemUsed,
        double NetRx, double NetTx, TimeSpan? Uptime);

    public static Sample Read()
    {
        var host = mach_host_self();

        double busy = 0, total = 0;
        var ticks = new int[4];
        var count = 4;
        if (host_statistics(host, HostCpuLoadInfo, ticks, ref count) == 0)
        {
            // Unsigned tick counters: user, system, idle, nice.
            double user = (uint)ticks[0], system = (uint)ticks[1], idle = (uint)ticks[2], nice = (uint)ticks[3];
            total = user + system + idle + nice;
            busy = total - idle;
        }

        var memTotal = SysctlUInt64("hw.memsize");
        ulong? memUsed = null;
        var vm = new int[VmInfo64Count];
        count = VmInfo64Count;
        if (SysctlUInt64("hw.pagesize") is { } pageSize && host_statistics64(host, HostVmInfo64, vm, ref count) == 0)
        {
            // Like "Memory Used" in Activity Monitor: app memory (internal − purgeable) + wired + compressed.
            ulong Page(int byteOffset) => (uint)vm[byteOffset / 4];
            var wired = Page(12);
            var purgeable = Page(88);
            var compressed = Page(128);
            var internalPages = Page(140);
            var app = internalPages > purgeable ? internalPages - purgeable : 0;
            memUsed = (app + wired + compressed) * pageSize;
            if (memTotal is { } t && memUsed > t)
                memUsed = t;
        }

        double rx = 0, tx = 0;
        foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (nic.NetworkInterfaceType == NetworkInterfaceType.Loopback || nic.OperationalStatus != OperationalStatus.Up)
                continue;
            try
            {
                var stats = nic.GetIPStatistics();
                rx += stats.BytesReceived;
                tx += stats.BytesSent;
            }
            catch (NetworkInformationException)
            {
            }
            catch (PlatformNotSupportedException)
            {
            }
        }

        return new Sample(busy, total, Environment.ProcessorCount, Load1(), memTotal, memUsed, rx, tx, Uptime());
    }

    /// <summary>vm.loadavg is struct loadavg { fixpt_t ldavg[3]; long fscale; }.</summary>
    private static double? Load1()
    {
        var buffer = new byte[24];
        var size = (nint)buffer.Length;
        if (sysctlbyname("vm.loadavg", buffer, ref size, IntPtr.Zero, 0) != 0 || size < 24)
            return null;
        var load = BitConverter.ToUInt32(buffer, 0);
        var scale = BitConverter.ToInt64(buffer, 16);
        return scale > 0 ? Math.Round((double)load / scale, 2) : null;
    }

    /// <summary>kern.boottime is a struct timeval (seconds first).</summary>
    private static TimeSpan? Uptime()
    {
        var buffer = new byte[16];
        var size = (nint)buffer.Length;
        if (sysctlbyname("kern.boottime", buffer, ref size, IntPtr.Zero, 0) != 0 || size < 8)
            return null;
        var boot = DateTimeOffset.FromUnixTimeSeconds(BitConverter.ToInt64(buffer, 0));
        var up = DateTimeOffset.UtcNow - boot;
        return up > TimeSpan.Zero ? up : null;
    }

    private static ulong? SysctlUInt64(string name)
    {
        var buffer = new byte[8];
        var size = (nint)buffer.Length;
        if (sysctlbyname(name, buffer, ref size, IntPtr.Zero, 0) != 0)
            return null;
        return size switch
        {
            8 => BitConverter.ToUInt64(buffer, 0),
            4 => BitConverter.ToUInt32(buffer, 0),
            _ => null,
        };
    }

    [DllImport(LibSystem)]
    private static extern uint mach_host_self();

    [DllImport(LibSystem)]
    private static extern int host_statistics(uint host, int flavor, [Out] int[] info, ref int count);

    [DllImport(LibSystem)]
    private static extern int host_statistics64(uint host, int flavor, [Out] int[] info, ref int count);

    [DllImport(LibSystem, CharSet = CharSet.Ansi)]
    private static extern int sysctlbyname([MarshalAs(UnmanagedType.LPUTF8Str)] string name, [Out] byte[] oldp, ref nint oldlenp, IntPtr newp, nint newlen);
}
