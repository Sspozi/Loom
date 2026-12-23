#include "loom_host.h"

int main(void) {
    loom_smooth_corners(true);
    loom_smooth_corners(false);
    if (loom_group_begin(0, 0, 16, 16, false)) {
        loom_group_next();
        loom_group_end(0, 1);
        return 1;
    }
    return loom_image_frame_count(0) != 0;
}
