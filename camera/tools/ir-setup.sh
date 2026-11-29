#!/bin/bash
# Route HM1092 -> csiphy0 -> csid3 -> vfe1_rdi0 -> /dev/video3 (raw Y10P)
set -e
M=/dev/media0
W=${W:-648}; H=${H:-368}
media-ctl -d $M -l '"msm_csiphy0":1->"msm_csid0":0[0]' 2>/dev/null || true
media-ctl -d $M -l '"msm_csid0":1->"msm_vfe0_rdi0":0[0]' 2>/dev/null || true
media-ctl -d $M -l '"msm_csiphy0":1->"msm_csid3":0[1]'
media-ctl -d $M -l '"msm_csid3":1->"msm_vfe1_rdi0":0[1]'
media-ctl -d $M -V '"hm1092 6-0024":0[fmt:Y10_1X10/'$W'x'$H' field:none]' 2>/dev/null || true
media-ctl -d $M -V '"msm_csiphy0":0[fmt:Y10_1X10/'$W'x'$H' field:none]'
media-ctl -d $M -V '"msm_csid3":0[fmt:Y10_1X10/'$W'x'$H' field:none]'
media-ctl -d $M -V '"msm_vfe1_rdi0":0[fmt:Y10_1X10/'$W'x'$H' field:none]'
v4l2-ctl -d /dev/video3 --set-fmt-video=width=$W,height=$H,pixelformat=${PIX:-Y10P}
