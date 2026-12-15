#!/bin/bash
# zcheck.sh IMG [zdb args...]: the pool of partition 1, through zdb (read only)
img=$1; shift
d=$(dirname $img)/pool-$(basename $img .img)
rm -rf $d; mkdir -p $d
dd if=$img of=$d/part.img bs=512 skip=2048 status=none
timeout 300 zdb -e -p $d "$@"
