# 编译 SCK 隐身验证套件。要求 macOS 14+ 与 Xcode Command Line Tools。

CC = clang
COCOA = -framework Cocoa
GRAPHICS = -framework CoreGraphics

.PHONY: all clean

all: victim capture

victim: src/victim.m
	$(CC) -fobjc-arc -O2 $(COCOA) $(GRAPHICS) -o $@ $<

capture: src/capture.m
	$(CC) -fobjc-arc -O2 $(COCOA) $(GRAPHICS) \
		-framework ScreenCaptureKit -framework CoreMedia -o $@ $<

clean:
	rm -f victim capture
