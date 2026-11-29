using MediaMtxPanel.Data;
using MediaMtxPanel.Services;

namespace MediaMtxPanel.Tests;

/// <summary>Host statistics of the panel's own Mac. Only does something on macOS (the macOS workflow runs it).</summary>
public class MacHostStatsTests
{
    [Fact]
    public async Task ReadsCpuMemoryLoadAndUptime()
    {
        if (!OperatingSystem.IsMacOS())
            return;

        var first = MacHostStats.Read();
        await Task.Delay(300);
        var second = MacHostStats.Read();

        Assert.True(first.CpuTotal > 0, "no CPU ticks");
        Assert.True(second.CpuTotal >= first.CpuTotal);
        Assert.True(second.CpuBusy <= second.CpuTotal);
        Assert.True(first.Cores > 0);
        Assert.True(first.MemTotal > 1024UL * 1024 * 1024, $"memory size {first.MemTotal}");
        Assert.NotNull(first.MemUsed);
        Assert.InRange(first.MemUsed!.Value, 1UL, first.MemTotal!.Value);
        Assert.NotNull(first.Load1);
        Assert.InRange(first.Load1!.Value, 0, 1000);
        Assert.NotNull(first.Uptime);
        Assert.True(first.Uptime > TimeSpan.Zero);
    }

    [Fact]
    public void LocalServerIsSupportedOnMac()
    {
        if (!OperatingSystem.IsMacOS())
            return;
        Assert.True(ServerMetricsReader.IsSupported(new MediaServer { Name = "Local", ApiUrl = "http://127.0.0.1:9997" }));
    }
}
