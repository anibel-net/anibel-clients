using Microsoft.UI.Xaml.Controls;
using Windows.Media.Playback;

namespace Anibel.App.Playback;

public sealed partial class WindowsMediaEngine
{
    // MF_MT_TRANSFER_FUNCTION
    private static readonly Guid TransferFunction = new("5fb0fce9-be5c-4935-a811-ec838f8eed93");
    private readonly Image _enhancedVideo;
    private Anime4K? _filter;
    private Task _prepareUpscale = Task.CompletedTask;
    private int _framePending;
    private bool _upscaleFailed;

    internal UpscaleMode Enhancement => _filter?.Mode ?? UpscaleMode.Off;
    internal bool IsUpscaled => _filter is not null;
    internal bool CanSelectUpscale => IsInitialized && _prepareUpscale.IsCompleted && _subtitle <= _subtitles.Tracks.Count;
    internal string UpscaleLabel => _subtitle > _subtitles.Tracks.Count ? "Anime4K · Без убудаваных субцітраў"
        : _upscaleFailed ? "Anime4K · Недаступна" : "Anime4K";

    internal Task SetUpscaleAsync(UpscaleMode mode)
    {
        if (_disposed || !CanSelectUpscale || mode == Enhancement) return Task.CompletedTask;
        DisableUpscale();
        if (mode == UpscaleMode.Off) return Task.CompletedTask;
        return _prepareUpscale = PrepareUpscaleAsync(mode);
    }

    private async Task PrepareUpscaleAsync(UpscaleMode mode)
    {
        try
        {
            var filter = await Anime4K.LoadAsync(_core, mode, _lifetime.Token);
            if (_disposed || _subtitle > _subtitles.Tracks.Count)
            {
                filter.Dispose();
                return;
            }
            _filter = filter;
            _upscaleFailed = false;
            _player.VideoFrameAvailable += OnVideoFrame;
            _player.IsVideoFrameServerEnabled = true;
            if (IsPaused) PresentFrame();
        }
        catch (OperationCanceledException) when (_disposed) { }
        catch { DisableUpscale(failed: true); }
    }

    // MediaPlayer raises the signal off the UI thread. Coalesce signals, then
    // copy its most recent frame instead of queuing a backlog of bitmaps.
    private void OnVideoFrame(MediaPlayer sender, object args)
    {
        if (Interlocked.Exchange(ref _framePending, 1) != 0) return;
        if (!_dispatcher.TryEnqueue(() =>
        {
            Interlocked.Exchange(ref _framePending, 0);
            PresentFrame();
        })) Interlocked.Exchange(ref _framePending, 0);
    }

    private void PresentFrame()
    {
        if (_disposed || _filter is null || _changingSource) return;
        try
        {
            var session = _player.PlaybackSession;
            if (session.NaturalVideoWidth == 0 || session.NaturalVideoHeight == 0) return;
            if (_enhancedVideo.Source is null && _item?.VideoTracks is { SelectedIndex: >= 0 } tracks)
            {
                // PQ and HLG require the native HDR path.
                var properties = tracks[tracks.SelectedIndex].GetEncodingProperties().Properties;
                if (properties.TryGetValue(TransferFunction, out var transfer)
                    && transfer is 15u or 16u) throw new NotSupportedException();
            }
            var output = _filter.Render(_player);
            if (!ReferenceEquals(_enhancedVideo.Source, output)) _enhancedVideo.Source = output;
        }
        catch { DisableUpscale(failed: true); }
    }

    private void DisableUpscale(bool failed = false)
    {
        _upscaleFailed = failed;
        if (_filter is null) return;
        var filter = _filter;
        _filter = null;
        _player.VideoFrameAvailable -= OnVideoFrame;
        _player.IsVideoFrameServerEnabled = false;
        _enhancedVideo.Source = null;
        filter.Dispose();
    }
}
