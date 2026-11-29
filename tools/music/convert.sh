#!/bin/zsh
# Converts the music to the raw files the game streams (see src/stream.h):
#
#   tools/music/convert.sh [album folder] [level track]
#
# 8-bit unsigned mono at 16055Hz (28MHz / 16 / 109), in whole 512-byte sectors.
# It isn't dithered: on these tracks that added about 4.7dB of hiss (A-weighted).
# Nor is it compressed, which changed the sound too much. Some tracks are boosted
# past what their highest peaks leave room for, with a limiter to hold just those
# peaks back, so nothing clips. Nothing can clip after this either: the hardware
# has room for every DAC and AY channel at full volume at once.
set -e

ALBUM=${1:-~/Documents/music/Hateville}
LEVEL=${2:-~/Documents/music/OJ1-A.wav}
cd "$(dirname "$0")/../.."
mkdir -p music
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

RATE=16055

PEAK=-1           # dBFS
PEAK_LINEAR=0.891 # the same, for the limiter

# When a track loops, the OS call that reopens it holds up the audio, and that
# happens when the last sector has been *read*. What's being heard then is up to
# the 9472 bytes the game buffers (an 8K FIFO and a 1.25K ring) further back, so end
# on more silence than that.
SILENCE=9728 # bytes: 19 sectors, 0.6 seconds

# convert <source file> <output name> <start> <end> <fade out> <boost>
# Times are in seconds. The boost is in dB, on top of the gain that takes the
# track's highest peak to PEAK. With a boost of 0, nothing is limited.
convert() {
  local out="music/$2.pcm" length=$(($4 - $3))
  local fade=$((length - $5))

  ffmpeg -v error -y -ss $3 -t $length -i "$1" -map 0:a:0 \
    -af "pan=mono|c0=0.5*c0+0.5*c1,aresample=$RATE:osf=flt" -f f32le "$WORK/mono"

  local peak=$(ffmpeg -hide_banner -nostats -f f32le -ar $RATE -ac 1 -i "$WORK/mono" \
    -af astats=measure_perchannel=none -f null - 2>&1 | sed -n 's/.*Peak level dB: //p')

  # The release is a compromise. A longer one holds the volume down after each
  # peak (at 100ms, 2-3 times as much of the level track was turned down), and a
  # shorter one distorts the bass (10ms doubled it on a 50Hz tone).
  local limiter=""
  if (($6 > 0)); then
    limiter="alimiter=limit=${PEAK_LINEAR}:level=false:attack=5:release=25:latency=true,"
  fi

  # The 5ms fade in is to avoid a click where a track doesn't start from silence
  ffmpeg -v error -y -f f32le -ar $RATE -ac 1 -i "$WORK/mono" \
    -af "volume=$((PEAK + $6 - peak))dB,${limiter}afade=t=in:d=0.005,afade=t=out:st=$fade:d=$5,aresample=osf=u8" \
    -c:a pcm_u8 -f u8 "$WORK/pcm"

  # Silence ($80), then enough more to fill the last sector. In a UTF-8 locale, tr
  # can write \200 as two bytes, so this sets the locale.
  local size=$(stat -f %z "$WORK/pcm")
  local padding=$((SILENCE + (512 - (size + SILENCE) % 512) % 512))
  head -c $padding /dev/zero | LC_ALL=C tr '\0' '\200' >> "$WORK/pcm"

  # Leave an identical file alone, so that it isn't synced again
  cmp -s "$WORK/pcm" "$out" || mv "$WORK/pcm" "$out"
  echo "$out: $(($(stat -f %z "$out") / 512)) sectors"
}

# Ends on the burst of radio static after the music stops dead, like the game over
# music does. In the original, speech starts at 137.48, which sounds out of place in
# the menu, so this stops in the 20ms gap just before it.
convert "$ALBUM/07 The Field Rises.mp3" OperationJeffMenu     0   137.47 0.01 1.5
convert "$ALBUM/17 Datasex.mp3"         OperationJeffLevelEnd 0.4 174   2   0
convert "$ALBUM/22 Orange Dust.mp3"     OperationJeffGameOver 0   240.2 0.4 0

# The game plays this one on half as many DACs as the rest, as the samples need the
# others, which makes it 6dB quieter. This boost brings it up to the game over
# music on average (in LUFS), though it starts quieter than that and builds up.
# The last 57 seconds of the original are silent. Keep it under 34 minutes (see
# src/stream.h).
convert "$LEVEL"                        OperationJeffLevel    0   1272  1   5
