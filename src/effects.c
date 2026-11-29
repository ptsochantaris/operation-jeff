#include "base.h"

static const struct ResourceInfo zapEffect = R_zzzap_pcm;
void effectZap(void) __z88dk_fastcall {
  playSample(&zapEffect, SAMPLE_TC_8K, 0);
}

static const struct ResourceInfo sirenEffect = R_siren_pcm;
void effectSiren(void) __z88dk_fastcall {
  playSample(&sirenEffect, SAMPLE_TC_8K, 0);
}

static const struct ResourceInfo stingEffect = R_sting_pcm;
void effectSting(void) __z88dk_fastcall {
  playSample(&stingEffect, SAMPLE_TC_16K, 0);
}

void effectFire(void) __z88dk_fastcall {
  ayChipSelect(0);
  aySetEnvelope(0, 1000);
  aySetPitch(1, 3344); // C2, 32.7Hz
  aySetAmplitude(1, 0x10);
  aySetMixer(1, 1, 0);
}

void effectLand(void) __z88dk_fastcall {
  ayChipSelect(0);
  aySetEnvelope(4, 2000);

  aySetPitch(0, 1672); // C3, 65.4Hz
  aySetPitch(2, 1672);

  aySetAmplitude(0, 0x10);
  aySetAmplitude(2, 0x10);

  aySetMixer(0, 1, 0);
  aySetMixer(2, 1, 0);
}

void effectExplosion(void) __z88dk_fastcall {
  ayChipSelect(1);
  aySetEnvelope(0, 3000);
  aySetNoise(16);

  aySetAmplitude(1, 0x10);
  aySetMixer(1, 0, 1);
}

void effectBomb(void) __z88dk_fastcall {
  ayChipSelect(1);
  aySetEnvelope(0, 30000);
  aySetNoise(31);

  aySetAmplitude(1, 0x10);
  aySetMixer(1, 0, 1);
}

void effectBombShort(void) __z88dk_fastcall {
  ayChipSelect(1);
  aySetEnvelope(0, 10000);
  aySetNoise(31);

  aySetAmplitude(1, 0x10);
  aySetMixer(1, 0, 1);
}

void effectBombRise(void) __z88dk_fastcall {
  ayChipSelect(1);
  aySetEnvelope(8, 500);
  aySetPitch(1, 332); // 329.4Hz

  aySetAmplitude(1, 0x10);
  aySetMixer(1, 1, 0);
}

void effectBombLightStart(void) __z88dk_fastcall {
  ayChipSelect(2);
  aySetEnvelope(8, 500);
  aySetNoise(1);

  aySetAmplitude(1, 0x10);
  aySetMixer(1, 0, 1);
}

void effectBombLightEnd(void) __z88dk_fastcall {
  ayChipSelect(2);
  aySetEnvelope(0, 5000);
  aySetNoise(1);

  aySetAmplitude(1, 0x10);
  aySetMixer(1, 0, 1);
}

void effectDamage(void) __z88dk_fastcall {
  ayChipSelect(1);
  aySetEnvelope(0, 10000);
  aySetNoise(16);

  aySetAmplitude(0, 0x10);
  aySetAmplitude(2, 0x10);

  aySetMixer(0, 0, 1);
  aySetMixer(2, 0, 1);
}

void effectBonus(void) __z88dk_fastcall {
  ayChipSelect(2);
  aySetEnvelope(0, 20000);
  aySetNoise(8);
  
  aySetPitch(1, 2594); // was C1, whose 6690 overflows the 12 bit period register and reaches the AY as this: 42.16Hz
  aySetAmplitude(1, 0x10);
  aySetMixer(1, 1, 1);
}
