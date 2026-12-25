using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using MediaMtxPanel.Data;
using MediaMtxPanel.Endpoints;
using MediaMtxPanel.Services;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace MediaMtxPanel.Tests;

/// <summary>The MediaMTX authentication hook (/api/mediamtx/auth): who may publish, read and use the API.</summary>
public class AuthHookTests
{
    private sealed record Setup(PanelFactory Factory, HttpClient Client, string Url, IDbContextFactory<ApplicationDbContext> Db,
        int PublicStream, int PrivateStream, int PaywallStream);

    private static async Task<Setup> SetupAsync()
    {
        var factory = new PanelFactory();
        var dbFactory = factory.Services.GetRequiredService<IDbContextFactory<ApplicationDbContext>>();
        await using var db = await dbFactory.CreateDbContextAsync();
        var server = await db.Servers.FirstAsync();
        server.ApiUser = "api";
        server.ApiPassword = "api-secret";
        StreamDefinition Stream(string name, bool publicRead, bool paywall) => new()
        {
            ServerId = server.Id, Name = name, WatchSlug = "slug-" + name, PublicRead = publicRead, PaywallEnabled = paywall,
            PublishUser = "pub-" + name, PublishPassword = "pubpass-" + name, ReadUser = "view-" + name, ReadPassword = "viewpass-" + name,
        };
        var open = Stream("open", publicRead: true, paywall: false);
        var closed = Stream("closed", publicRead: false, paywall: false);
        var paid = Stream("paid", publicRead: true, paywall: true);
        db.Streams.AddRange(open, closed, paid);
        await db.SaveChangesAsync();
        db.Orders.AddRange(
            new TicketOrder { StreamId = paid.Id, Status = OrderStatus.Paid, AccessToken = "good-ticket", AccessExpiresAt = DateTime.UtcNow.AddHours(1) },
            new TicketOrder { StreamId = paid.Id, Status = OrderStatus.Paid, AccessToken = "old-ticket", AccessExpiresAt = DateTime.UtcNow.AddHours(-1) },
            new TicketOrder { StreamId = paid.Id, Status = OrderStatus.Open, AccessToken = "open-ticket", AccessExpiresAt = DateTime.UtcNow.AddHours(1) });
        await db.SaveChangesAsync();
        return new Setup(factory, factory.Client(), $"/api/mediamtx/auth?secret={Uri.EscapeDataString(server.HookSecret)}", dbFactory,
            open.Id, closed.Id, paid.Id);
    }

    private static async Task<HttpStatusCode> AskAsync(Setup s, string action, string path, string user = "", string password = "",
        string? token = null, string ip = "203.0.113.9")
    {
        using var response = await s.Client.PostAsJsonAsync(s.Url, new { action, path, user, password, token, ip, protocol = "hls" });
        return response.StatusCode;
    }

    [Fact]
    public async Task Unknown_or_missing_secret_is_forbidden()
    {
        var s = await SetupAsync();
        using var _ = s.Factory;
        Assert.Equal(HttpStatusCode.Forbidden, (await s.Client.PostAsJsonAsync("/api/mediamtx/auth?secret=nope", new { action = "read", path = "open" })).StatusCode);
        Assert.Equal(HttpStatusCode.Forbidden, (await s.Client.PostAsJsonAsync("/api/mediamtx/auth", new { action = "read", path = "open" })).StatusCode);
    }

    [Fact]
    public async Task Publishing_needs_the_publish_credentials()
    {
        var s = await SetupAsync();
        using var _ = s.Factory;
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "publish", "closed", "pub-closed", "pubpass-closed"));
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "publish", "closed", "pub-closed", "wrong"));
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "publish", "closed", "view-closed", "viewpass-closed"));
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "publish", "missing", "pub-closed", "pubpass-closed"));
        // WHIP sends the credentials as a bearer token "user:pass".
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "publish", "closed", token: "pub-closed:pubpass-closed"));
    }

    [Fact]
    public async Task Reading_follows_public_read_credentials_and_tickets()
    {
        var s = await SetupAsync();
        using var _ = s.Factory;
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "read", "open"));
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "read", "closed"));
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "read", "closed", "view-closed", "viewpass-closed"));
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "read", "closed", "pub-closed", "pubpass-closed"));

        // A paywall overrides "public": only a paid, unexpired ticket of this stream (or the stream's credentials) works.
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "read", "paid"));
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "read", "paid", MediaMtxAuthEndpoint.TicketUser, "good-ticket"));
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "read", "paid", MediaMtxAuthEndpoint.TicketUser, "old-ticket"));
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "read", "paid", MediaMtxAuthEndpoint.TicketUser, "open-ticket"));
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "read", "paid", "view-paid", "viewpass-paid"));
        // Tickets are for live viewing only, and recordings of a public stream are not public.
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "playback", "paid", MediaMtxAuthEndpoint.TicketUser, "good-ticket"));
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "playback", "open"));
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "playback", "open", "view-open", "viewpass-open"));
    }

    [Fact]
    public async Task Disabled_streams_and_servers_are_refused()
    {
        var s = await SetupAsync();
        using var _ = s.Factory;
        await using (var db = await s.Db.CreateDbContextAsync())
            await db.Streams.Where(x => x.Id == s.PublicStream).ExecuteUpdateAsync(u => u.SetProperty(x => x.Enabled, false));
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "read", "open"));
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "publish", "open", "pub-open", "pubpass-open"));

        await using (var db = await s.Db.CreateDbContextAsync())
            await db.Servers.ExecuteUpdateAsync(u => u.SetProperty(x => x.Enabled, false));
        Assert.Equal(HttpStatusCode.Forbidden, await AskAsync(s, "read", "closed", "view-closed", "viewpass-closed"));
    }

    [Fact]
    public async Task Api_access_needs_the_server_api_credentials()
    {
        var s = await SetupAsync();
        using var _ = s.Factory;
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "api", "", "api", "api-secret"));
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "metrics", "", "api", "api-secret"));
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "api", "", "api", "wrong"));
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "unknown", "open"));
    }

    [Fact]
    public async Task Allowed_reads_are_counted_as_viewers()
    {
        var s = await SetupAsync();
        using var _ = s.Factory;
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "read", "open", ip: "203.0.113.20"));
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "read", "open", ip: "203.0.113.20"));
        Assert.Equal(HttpStatusCode.OK, await AskAsync(s, "read", "paid", MediaMtxAuthEndpoint.TicketUser, "good-ticket", ip: "203.0.113.20"));
        Assert.Equal(HttpStatusCode.Unauthorized, await AskAsync(s, "read", "closed", ip: "203.0.113.21"));

        var reports = s.Factory.Services.GetRequiredService<ViewerReportService>();
        await using var db = await s.Db.CreateDbContextAsync();
        var visits = await db.ViewerVisits.OrderBy(v => v.StreamId).ToListAsync();
        Assert.Equal(2, visits.Count);
        Assert.Equal(s.PublicStream, visits[0].StreamId);
        Assert.Equal(reports.ViewerKey("203.0.113.20", null), visits[0].ViewerKey);
        Assert.Equal(s.PaywallStream, visits[1].StreamId);
        Assert.Equal(reports.ViewerKey("203.0.113.20", "good-ticket"), visits[1].ViewerKey);
        Assert.DoesNotContain(visits, v => v.StreamId == s.PrivateStream);
    }

    [Fact]
    public void Viewer_key_is_the_truncated_hmac_of_ip_and_ticket()
    {
        using var factory = new PanelFactory();
        var reports = factory.Services.GetRequiredService<ViewerReportService>();
        reports.ViewerKey("warm-up", null);
        var secret = Convert.FromBase64String(factory.Services.GetRequiredService<PanelSettingsStore>().Current.ViewerKeySecret!);

        using var hmac = new HMACSHA256(secret);
        var expected = Convert.ToHexStringLower(hmac.ComputeHash(Encoding.UTF8.GetBytes("203.0.113.7|ticket-token")), 0, 12);
        Assert.Equal(expected, reports.ViewerKey("203.0.113.7", "ticket-token"));
        Assert.Equal(24, expected.Length);
    }
}
