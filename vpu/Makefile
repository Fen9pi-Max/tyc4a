CC = gcc
GST_CFLAGS = $(shell pkg-config --cflags gstreamer-1.0 gstreamer-video-1.0 gstreamer-base-1.0 gstreamer-pbutils-1.0 gstreamer-allocators-1.0)
GST_LIBS = $(shell pkg-config --libs gstreamer-1.0 gstreamer-video-1.0 gstreamer-base-1.0 gstreamer-pbutils-1.0 gstreamer-allocators-1.0)
MPP_CFLAGS = -I/usr/local/include/rockchip
MPP_LIBS = -L/usr/local/lib -lrockchip_mpp
DRM_CFLAGS = $(shell pkg-config --cflags libdrm)
DRM_LIBS = $(shell pkg-config --libs libdrm)

CFLAGS = -fPIC -Wall -O2 $(GST_CFLAGS) $(MPP_CFLAGS) $(DRM_CFLAGS) \
	'-DVERSION="1.0"' '-DPACKAGE="rockchipmpp"' '-DGST_LICENSE="LGPL"' \
	'-DGST_PACKAGE="rockchipmpp"' '-DPACKAGE_NAME="rockchipmpp"' \
	'-DGST_PACKAGE_NAME="Rockchip MPP"' '-DGST_PACKAGE_ORIGIN="local"'

LDFLAGS = -shared
LIBS = $(GST_LIBS) $(MPP_LIBS) $(DRM_LIBS)
PLUGIN = libgstmppvideo.so

SRCS = gst/rockchipmpp/gstmpp.c gst/rockchipmpp/gstmppvideodec.c gst/rockchipmpp/gstmppallocator.c gst/rockchipmpp/gstmppdecbufferpool.c
OBJS = $(SRCS:.c=.o)

all: $(PLUGIN)
$(PLUGIN): $(OBJS)
	$(CC) $(LDFLAGS) -o $@ $(OBJS) $(LIBS)
%.o: %.c
	$(CC) $(CFLAGS) -c -o $@ $<
clean:
	rm -f $(OBJS) $(PLUGIN)
install: $(PLUGIN)
	install -m 755 $(PLUGIN) /usr/lib/aarch64-linux-gnu/gstreamer-1.0/
.PHONY: all clean install
