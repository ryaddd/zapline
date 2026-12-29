// Fonctions de libvlc 3 présentes dans VLCKit mais absentes de son module Swift : recevoir les images une par une.
#ifndef VLCImages_h
#define VLCImages_h

typedef void *(*vlc_images_lock)(void *opaque, void **planes);
typedef void (*vlc_images_unlock)(void *opaque, void *picture, void *const *planes);
typedef void (*vlc_images_display)(void *opaque, void *picture);
typedef unsigned (*vlc_images_setup)(void **opaque, char *chroma, unsigned *width, unsigned *height, unsigned *pitches, unsigned *lines);
typedef void (*vlc_images_cleanup)(void *opaque);

void libvlc_video_set_callbacks(void *player, vlc_images_lock lock, vlc_images_unlock unlock, vlc_images_display display, void *opaque);
void libvlc_video_set_format_callbacks(void *player, vlc_images_setup setup, vlc_images_cleanup cleanup);

/// Trois plans de 10 bits (VLC) vers deux plans de 10 bits calés en haut (Apple).
void zap_pack10(const void *y, const void *u, const void *v, long yStride, long uvStride,
                void *light, long lightStride, void *color, long colorStride, long width, long height);

#endif
