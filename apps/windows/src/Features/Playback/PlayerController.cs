using Anibel.App.Core;
using Microsoft.UI.Xaml.Controls;

namespace Anibel.App.Playback;

public sealed class PlayerSurfaces
{
    public required MediaPlayerElement VideoPanel
    {
        get; init;
    }
    public required Image EnhancedVideo { get; init; }
    public required Image SubtitleOverlay { get; init; }
    public required Panel EmbedHost
    {
        get; init;
    }
}
public sealed record OpenPlaybackDto(ulong SessionId, PlaybackIntentDto Intent, string[] SubtitlePaths, string ConfigDirectory, bool PreferDub);
public sealed record PlaybackActionDto(double? SeekTo);
internal sealed record ContinueEpisodeDto(EpisodeDto? Episode);

/// <summary>Native engine adapter. Rust owns sources, assets, resume and history.</summary>
public sealed class PlayerController(ICoreClient core) : IDisposable
{
    private CancellationTokenSource _cts = new();
    private CancellationTokenSource? _advance;
    private IPlayerEngine? _engine;
    private ulong _sessionId;
    private ulong _sequence;
    private bool _disposed;
    private Task _reports = Task.CompletedTask;
    private readonly LinkedList<PlaybackReport> _pendingReports = [];
    private bool _sendingReports;
    private readonly List<Task> _engineCleanup = [];
    private sealed record PlaybackReport(ulong SessionId, ulong Sequence, string Event, double Position, double Duration);
    private readonly HashSet<Task> _starts = [];

    public event Action? Ready;
    public event Action? Ended;
    public event Action<string>? Error;
    public event Action<double, double>? PositionChanged;
    public event Action<bool>? PauseChanged;
    public event Action<bool>? BufferingChanged;
    public IPlayerEngine? Engine => _engine;
    public IPlaybackControls? Controls => _engine as IPlaybackControls;
    public PlaybackIntentDto? Intent
    {
        get; private set;
    }
    public bool IsDisposed => _disposed;

    public Task StartAsync(string url, string? episodeId, PlayerSurfaces surfaces, string? episodeType = null, string? downloadId = null, string? mediaId = null)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        var start = StartCoreAsync(url, episodeId, surfaces, episodeType, downloadId, mediaId);
        Track(start);
        return start;
    }

    internal Task<EpisodeDto?> NextEpisodeAsync(string mediaId, string afterEpisodeId)
    {
        if (_disposed || _advance is not null || _sessionId == 0) return Task.FromResult<EpisodeDto?>(null);
        var task = FindNextAsync(mediaId, afterEpisodeId);
        Track(task);
        return task;
    }

    private async Task<EpisodeDto?> FindNextAsync(string mediaId, string afterEpisodeId)
    {
        using var pending = CancellationTokenSource.CreateLinkedTokenSource(_cts.Token);
        _advance = pending;
        try
        {
            var value = await core.CallAsync<ContinueEpisodeDto>(CoreCommand.ContinueEpisode,
                new { mediaId, afterEpisodeId }, pending.Token);
            return pending.IsCancellationRequested ? null : value.Episode;
        }
        catch (OperationCanceledException) when (pending.IsCancellationRequested) { return null; }
        finally { _advance = null; }
    }

    private void Track(Task start)
    {
        _starts.Add(start);
        _ = RemoveStartAsync(start);
    }

    private async Task RemoveStartAsync(Task start)
    {
        try { await start; }
        catch { /* The caller displays the load error. */ }
        finally { _starts.Remove(start); }
    }

    private async Task StartCoreAsync(string url, string? episodeId, PlayerSurfaces surfaces, string? episodeType, string? downloadId, string? mediaId)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        // Apply audio preferences before the next source can start playing.
        var previous = _engine as WindowsMediaEngine;
        var volume = previous is { IsInitialized: true } ? previous.Volume : (double?)null;
        var muted = previous is { IsInitialized: true, IsMuted: true };
        var mode = previous?.Enhancement ?? UpscaleMode.Off;
        var ct = BeginPlayback();
        var opened = await core.CallAsync<OpenPlaybackDto>(CoreCommand.PlaybackOpen, new
        {
            url,
            episodeId,
            downloadId,
            episodeType,
            preferDash = true
        }, ct);
        if (ct.IsCancellationRequested || _disposed)
        {
            await core.CallAsync<PlaybackActionDto>(CoreCommand.PlaybackReport, new
            {
                sessionId = opened.SessionId,
                sequence = 1,
                @event = "close"
            });
            ct.ThrowIfCancellationRequested();
            return;
        }
        _sessionId = opened.SessionId;
        _sequence = 0;
        Intent = opened.Intent;
        IPlayerEngine engine;
        if (Intent.Kind == PlaybackKind.Embed)
            engine = new WebView2Engine(surfaces.EmbedHost);
        else
        {
            var native = new WindowsMediaEngine(core, surfaces.VideoPanel, surfaces.EnhancedVideo, surfaces.SubtitleOverlay,
                opened.ConfigDirectory, opened.PreferDub);
            if (volume is { } level)
            {
                native.SetVolume(level);
                native.SetMute(muted);
            }
            engine = native;
        }
        _engine = engine;
        Wire(engine);
        await engine.LoadAsync(Intent, opened.SubtitlePaths, ct);
        if (ct.IsCancellationRequested || !engine.IsInitialized) return;
        if (mode != UpscaleMode.Off && engine is WindowsMediaEngine active)
            await active.SetUpscaleAsync(mode);
        if (!ct.IsCancellationRequested && mediaId is not null && episodeId is not null && episodeType is "dub" or "sub")
        {
            try
            {
                await core.CallAsync<System.Text.Json.JsonElement>(CoreCommand.RememberEpisode,
                    new { mediaId, episodeId, episodeType }, ct);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
            catch (Exception) { Services.Diag.Log("Cannot save the selected episode."); }
        }
    }
    private void Wire(IPlayerEngine engine)
    {
        engine.Ready += OnReady;
        engine.Ended += OnEnded;
        engine.Error += OnError;
        engine.PositionChanged += OnPosition;
        engine.PauseChanged += OnPause;
        if (engine is WindowsMediaEngine native) native.BufferingChanged += OnBuffering;
    }
    private void Unwire(IPlayerEngine engine)
    {
        engine.Ready -= OnReady;
        engine.Ended -= OnEnded;
        engine.Error -= OnError;
        engine.PositionChanged -= OnPosition;
        engine.PauseChanged -= OnPause;
        if (engine is WindowsMediaEngine native) native.BufferingChanged -= OnBuffering;
    }
    private void OnReady()
    {
        QueueReport("ready");
        Ready?.Invoke();
    }
    private void OnEnded()
    {
        QueueReport("ended");
        Ended?.Invoke();
    }
    private void OnPosition(double position, double duration)
    {
        PositionChanged?.Invoke(position, duration);
        QueueReport("position", position, duration);
    }
    private void OnError(string error) => Error?.Invoke(error);
    private void OnPause(bool paused) => PauseChanged?.Invoke(paused);
    private void OnBuffering(bool buffering) => BufferingChanged?.Invoke(buffering);
    private void QueueReport(string kind, double? position = null, double? duration = null)
    {
        if (_sessionId == 0)
            return;
        var id = _sessionId;
        var request = new PlaybackReport(id, checked(++_sequence), kind,
            Math.Max(0, position ?? Controls?.Position ?? 0),
            Math.Max(0, duration ?? Controls?.Duration ?? 0));
        if (kind == "position" && _pendingReports.Last is { Value: var last } tail
            && last.Event == "position" && last.SessionId == id)
            tail.Value = request;
        else
            _pendingReports.AddLast(request);
        if (!_sendingReports) _reports = SendReportsAsync();
    }
    private async Task SendReportsAsync()
    {
        _sendingReports = true;
        try
        {
            while (_pendingReports.First is { } next)
            {
                var request = next.Value;
                _pendingReports.RemoveFirst();
                try
                {
                    using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
                    var action = await core.CallAsync<PlaybackActionDto>(CoreCommand.PlaybackReport, new { sessionId = request.SessionId, sequence = request.Sequence, @event = request.Event, position = request.Position, duration = request.Duration }, timeout.Token);
                    if (!_disposed && request.SessionId == _sessionId && action.SeekTo is { } seek)
                        Controls?.Seek(seek);
                }
                catch (Exception ex) { Anibel.App.Services.Diag.Log($"playback report: {ex.Message}"); }
            }
        }
        finally { _sendingReports = false; }
    }
    public void TogglePause()
    {
        _advance?.Cancel();
        Controls?.TogglePause();
    }
    public void Seek(double seconds)
    {
        _advance?.Cancel();
        Controls?.Seek(seconds);
    }
    public void SetVolume(double volume) => Controls?.SetVolume(volume);
    public void SetMute(bool mute) => Controls?.SetMute(mute);
    public void SetSubTrack(long id) => Controls?.SetSubTrack(id);
    public void Resize(uint width, uint height) => Controls?.Resize(width, height);
    public void InvalidateSurface() => Controls?.InvalidateSurface();
    private CancellationToken BeginPlayback()
    {
        StopEngine();
        _cts.Dispose();
        _cts = new CancellationTokenSource();
        return _cts.Token;
    }
    private void StopEngine()
    {
        _cts.Cancel();
        QueueReport("close");
        _sessionId = 0;
        if (_engine is { } engine)
        {
            Unwire(engine);
            engine.Dispose();
            if (engine is WindowsMediaEngine native) _engineCleanup.Add(native.CleanupCompleted);
            _engineCleanup.RemoveAll(task => task.IsCompletedSuccessfully);
            _engine = null;
        }
    }
    internal void AttachForTesting(IPlayerEngine engine, ulong sessionId)
    {
        BeginPlayback();
        _engine = engine;
        _sessionId = sessionId;
        _sequence = 0;
        Wire(engine);
    }
    internal Task ReportsCompleted => DrainAsync();

    private async Task DrainAsync()
    {
        // A cancelled open can still return a core session which must be closed.
        try { await Task.WhenAll(_starts.ToArray()); }
        catch { /* Start errors have already been reported to the view. */ }
        await _reports;
        await Task.WhenAll(_engineCleanup);
    }
    public void Dispose()
    {
        if (_disposed)
            return;
        _disposed = true;
        StopEngine();
        _cts.Dispose();
    }
}
