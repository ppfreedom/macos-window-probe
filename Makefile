# 编译探针。universal 目标产出 arm64 + x86_64 通用二进制，供无 Xcode 的测试机直接运行。

CC = clang
ARCHS = -arch arm64 -arch x86_64
COCOA = -framework Cocoa
GRAPHICS = -framework CoreGraphics
SCK = -framework ScreenCaptureKit -framework CoreMedia

.PHONY: all universal clean

all: victim capture

victim: src/victim.m
	$(CC) -fobjc-arc -O2 $(COCOA) $(GRAPHICS) -o $@ $<

capture: src/capture.m
	$(CC) -fobjc-arc -O2 $(COCOA) $(GRAPHICS) $(SCK) -o $@ $<

universal:
	$(CC) -fobjc-arc -O2 $(ARCHS) $(COCOA) $(GRAPHICS) -o victim src/victim.m
	$(CC) -fobjc-arc -O2 $(ARCHS) $(COCOA) $(GRAPHICS) $(SCK) -o capture src/capture.m
	file victim capture

clean:
	rm -f victim capture
