#include "CoolFFmpeg.h"
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/opt.h>
#include <libswscale/swscale.h>

#define CHECK(call) do { result = (call); if (result < 0) goto done; } while (0)

typedef struct {
    AVFormatContext *out;
    AVCodecContext *enc;
    AVStream *video;
    AVPacket *packet;
} Writer;

static int encode(Writer *w, AVFrame *frame) {
    int r = avcodec_send_frame(w->enc, frame);
    if (r < 0) return r;
    while ((r = avcodec_receive_packet(w->enc, w->packet)) >= 0) {
        av_packet_rescale_ts(w->packet, w->enc->time_base, w->video->time_base);
        w->packet->stream_index = w->video->index;
        r = av_interleaved_write_frame(w->out, w->packet);
        if (r < 0) return r;
    }
    return (r == AVERROR(EAGAIN) || r == AVERROR_EOF) ? 0 : r;
}

int cool_convert(const char *input, const char *output, CoolProgress progress, void *context) {
    AVFormatContext *in = NULL;
    AVCodecContext *dec = NULL;
    Writer w = {0};
    AVPacket *pkt = av_packet_alloc();
    AVFrame *src = av_frame_alloc(), *dst = av_frame_alloc();
    struct SwsContext *scale = NULL;
    AVStream *audio = NULL;
    int result = AVERROR(ENOMEM);
    w.packet = av_packet_alloc();
    if (!pkt || !src || !dst || !w.packet) goto done;
    const AVInputFormat *mov = av_find_input_format("mov");
    CHECK(avformat_open_input(&in, input, mov, NULL));
    CHECK(avformat_find_stream_info(in, NULL));
    const AVCodec *decoder = NULL;
    int v = av_find_best_stream(in, AVMEDIA_TYPE_VIDEO, -1, -1, &decoder, 0);
    CHECK(v);
    int a = av_find_best_stream(in, AVMEDIA_TYPE_AUDIO, -1, v, NULL, 0);
    AVStream *track = in->streams[v];
    dec = avcodec_alloc_context3(decoder);
    if (!dec) { result = AVERROR(ENOMEM); goto done; }
    CHECK(avcodec_parameters_to_context(dec, track->codecpar));
    dec->pkt_timebase = track->time_base;
    dec->thread_count = 3;
    CHECK(avcodec_open2(dec, decoder, NULL));
    CHECK(avformat_alloc_output_context2(&w.out, NULL, "mp4", output));
    const AVCodec *encoder = avcodec_find_encoder_by_name("h264_videotoolbox");
    if (!encoder) { result = AVERROR_ENCODER_NOT_FOUND; goto done; }
    w.enc = avcodec_alloc_context3(encoder);
    w.video = avformat_new_stream(w.out, NULL);
    if (!w.enc || !w.video) { result = AVERROR(ENOMEM); goto done; }
    w.enc->width = dst->width = (dec->width + 1) & ~1;
    w.enc->height = dst->height = (dec->height + 1) & ~1;
    w.enc->pix_fmt = dst->format = AV_PIX_FMT_NV12;
    w.enc->time_base = track->time_base;
    w.enc->framerate = av_guess_frame_rate(in, track, NULL);
    w.enc->sample_aspect_ratio = track->sample_aspect_ratio;
    w.enc->bit_rate = av_clip64((int64_t)dst->width * dst->height * 4, 1500000, 24000000);
    w.enc->gop_size = 60;
    w.enc->max_b_frames = 0;
    w.enc->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    av_opt_set_int(w.enc->priv_data, "allow_sw", 1, 0);
    CHECK(avcodec_open2(w.enc, encoder, NULL));
    CHECK(avcodec_parameters_from_context(w.video->codecpar, w.enc));
    w.video->time_base = w.enc->time_base;
    const AVPacketSideData *matrix = av_packet_side_data_get(track->codecpar->coded_side_data,
        track->codecpar->nb_coded_side_data, AV_PKT_DATA_DISPLAYMATRIX);
    if (matrix) {
        AVPacketSideData *copy = av_packet_side_data_new(&w.video->codecpar->coded_side_data,
            &w.video->codecpar->nb_coded_side_data, matrix->type, matrix->size, 0);
        if (!copy) { result = AVERROR(ENOMEM); goto done; }
        memcpy(copy->data, matrix->data, matrix->size);
    }
    if (a >= 0) {
        audio = avformat_new_stream(w.out, NULL);
        if (!audio) { result = AVERROR(ENOMEM); goto done; }
        CHECK(avcodec_parameters_copy(audio->codecpar, in->streams[a]->codecpar));
        audio->time_base = in->streams[a]->time_base;
    }
    CHECK(av_frame_get_buffer(dst, 32));
    CHECK(avio_open(&w.out->pb, output, AVIO_FLAG_WRITE));
    CHECK(avformat_write_header(w.out, NULL));
    int64_t last = AV_NOPTS_VALUE;
    for (;;) {
        int read = av_read_frame(in, pkt);
        if (read < 0 && read != AVERROR_EOF) { result = read; goto done; }
        if (read == AVERROR_EOF || pkt->stream_index == v) {
            CHECK(avcodec_send_packet(dec, read < 0 ? NULL : pkt));
            while ((result = avcodec_receive_frame(dec, src)) >= 0) {
                // A resolution switch may repeat the last presentation instant.
                // Prefer the container PTS: best_effort_timestamp can stay shifted
                // by a frame until the decoder drains, duplicating the final PTS.
                int64_t pts = src->pts == AV_NOPTS_VALUE ? src->best_effort_timestamp : src->pts;
                if (pts == AV_NOPTS_VALUE || pts < last) { result = AVERROR_INVALIDDATA; goto done; }
                if (pts == last) {
                    av_frame_unref(src);
                    continue;
                }
                CHECK(av_frame_make_writable(dst));
                scale = sws_getCachedContext(scale, src->width, src->height, src->format,
                    dst->width, dst->height, dst->format, SWS_BILINEAR, NULL, NULL, NULL);
                if (!scale) { result = AVERROR(ENOMEM); goto done; }
                CHECK(sws_scale(scale, (const uint8_t *const *)src->data, src->linesize,
                                0, src->height, dst->data, dst->linesize));
                dst->pts = pts;
                dst->duration = src->duration;
                last = dst->pts;
                double fraction = in->duration > 0
                    ? last * av_q2d(track->time_base) * AV_TIME_BASE / in->duration : 0;
                if (progress && progress(context, fraction)) { result = AVERROR_EXIT; goto done; }
                CHECK(encode(&w, dst));
                av_frame_unref(src);
            }
            if (result != AVERROR(EAGAIN) && result != AVERROR_EOF) goto done;
        } else if (audio && pkt->stream_index == a) {
            av_packet_rescale_ts(pkt, in->streams[a]->time_base, audio->time_base);
            pkt->stream_index = audio->index;
            CHECK(av_interleaved_write_frame(w.out, pkt));
        }
        av_packet_unref(pkt);
        if (read < 0) break;
    }
    CHECK(encode(&w, NULL));
    CHECK(av_write_trailer(w.out));
    CHECK(avio_closep(&w.out->pb));
done:
    if (w.out) avio_closep(&w.out->pb);
    avformat_free_context(w.out);
    avformat_close_input(&in);
    avcodec_free_context(&dec);
    avcodec_free_context(&w.enc);
    av_packet_free(&pkt);
    av_packet_free(&w.packet);
    av_frame_free(&src);
    av_frame_free(&dst);
    sws_freeContext(scale);
    return result;
}

struct CoolReader {
    AVFormatContext *input;
    AVCodecContext *decoder;
    AVPacket *packet;
    AVFrame *frame, *rgb;
    struct SwsContext *scale;
    int video, started, ended;
    double position, target;
};

void cool_close(CoolReader *r) {
    if (!r) return;
    avformat_close_input(&r->input);
    avcodec_free_context(&r->decoder);
    av_packet_free(&r->packet);
    av_frame_free(&r->frame);
    av_frame_free(&r->rgb);
    sws_freeContext(r->scale);
    av_free(r);
}

CoolReader *cool_open(const char *path) {
    CoolReader *r = av_mallocz(sizeof(*r));
    if (!r) return NULL;
    const AVCodec *codec = NULL;
    r->packet = av_packet_alloc();
    r->frame = av_frame_alloc();
    r->rgb = av_frame_alloc();
    if (!r->packet || !r->frame || !r->rgb ||
        avformat_open_input(&r->input, path, av_find_input_format("mov"), NULL) < 0 ||
        avformat_find_stream_info(r->input, NULL) < 0) goto fail;
    r->video = av_find_best_stream(r->input, AVMEDIA_TYPE_VIDEO, -1, -1, &codec, 0);
    if (r->video < 0) goto fail;
    AVStream *track = r->input->streams[r->video];
    r->decoder = avcodec_alloc_context3(codec);
    if (!r->decoder || avcodec_parameters_to_context(r->decoder, track->codecpar) < 0) goto fail;
    r->decoder->pkt_timebase = track->time_base;
    r->decoder->thread_count = 3;
    if (avcodec_open2(r->decoder, codec, NULL) < 0) goto fail;
    return r;
fail:
    cool_close(r);
    return NULL;
}

static int next_picture(CoolReader *r) {
    for (;;) {
        int status = avcodec_receive_frame(r->decoder, r->frame);
        if (status != AVERROR(EAGAIN)) return status;
        do {
            av_packet_unref(r->packet);
            status = av_read_frame(r->input, r->packet);
        } while (status >= 0 && r->packet->stream_index != r->video);
        if (status < 0 && status != AVERROR_EOF) return status;
        status = avcodec_send_packet(r->decoder, status < 0 ? NULL : r->packet);
        if (status < 0) return status;
    }
}

int cool_frame(CoolReader *r, double seconds, unsigned char **pixels, int *width, int *height, int *stride) {
    AVStream *track = r->input->streams[r->video];
    double tick = av_q2d(track->time_base);
    double origin = r->input->start_time == AV_NOPTS_VALUE ? 0 : r->input->start_time / (double)AV_TIME_BASE;
    int result;
    if (seconds < r->target - 0.001 || seconds > r->target + 0.5) {
        CHECK(av_seek_frame(r->input, r->video, (int64_t)((seconds + origin) / tick), AVSEEK_FLAG_BACKWARD));
        avcodec_flush_buffers(r->decoder);
        r->started = r->ended = 0;
    }
    r->target = seconds;
    if (r->ended || (r->started && r->position >= seconds)) return 0;
    AVFrame *f = r->frame, *rgb = r->rgb;
    // Bound each pull so a new scrub target can supersede a long GOP.
    for (int i = 0; ; ++i) {
        result = next_picture(r);
        if (result == AVERROR_EOF) { r->ended = 1; return 0; }
        if (result < 0) return result;
        int64_t pts = f->pts == AV_NOPTS_VALUE ? f->best_effort_timestamp : f->pts;
        if (pts == AV_NOPTS_VALUE) return AVERROR_INVALIDDATA;
        r->position = pts * tick - origin;
        r->started = 1;
        if (r->position >= seconds || r->position + f->duration * tick >= r->input->duration / (double)AV_TIME_BASE) break;
        if (i == 11) return 2;
    }
    if (rgb->width != f->width || rgb->height != f->height) {
        av_frame_unref(rgb);
        rgb->width = f->width;
        rgb->height = f->height;
        rgb->format = AV_PIX_FMT_BGRA;
        CHECK(av_frame_get_buffer(rgb, 32));
    }
    r->scale = sws_getCachedContext(r->scale, f->width, f->height, f->format,
        rgb->width, rgb->height, rgb->format, SWS_BILINEAR, NULL, NULL, NULL);
    if (!r->scale) return AVERROR(ENOMEM);
    CHECK(sws_scale(r->scale, (const uint8_t *const *)f->data, f->linesize, 0, f->height, rgb->data, rgb->linesize));
    *pixels = rgb->data[0];
    *stride = rgb->linesize[0];
    *width = rgb->width;
    *height = rgb->height;
    return 1;
done:
    return result;
}
