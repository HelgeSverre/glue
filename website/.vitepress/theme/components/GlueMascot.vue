<script setup lang="ts">
import { onBeforeUnmount, ref } from "vue";

const poked = ref(false);
let pokeTimer: ReturnType<typeof setTimeout> | null = null;

function poke() {
  poked.value = false;
  requestAnimationFrame(() => {
    poked.value = true;
  });
  if (pokeTimer) clearTimeout(pokeTimer);
  pokeTimer = setTimeout(() => {
    poked.value = false;
  }, 850);
}

onBeforeUnmount(() => {
  if (pokeTimer) clearTimeout(pokeTimer);
});
</script>

<template>
  <button
    type="button"
    class="gm-stage"
    :class="{ 'is-poked': poked }"
    @click="poke"
    aria-label="Glue mascot"
  >
    <svg
      class="gm-svg"
      viewBox="0 0 180 154"
      width="172"
      height="148"
      fill="none"
      xmlns="http://www.w3.org/2000/svg"
      aria-hidden="true"
    >
      <!-- Subtle ground puddle shadow -->
      <ellipse cx="90" cy="138" rx="60" ry="7.5" fill="#14141a" />

      <!-- Detached side droplets -->
      <ellipse
        cx="34"
        cy="137"
        rx="6.5"
        ry="3.4"
        fill="#FACC15"
        stroke="#CA8A04"
        stroke-width="1.6"
      />
      <ellipse
        cx="148"
        cy="138"
        rx="8"
        ry="4"
        fill="#FACC15"
        stroke="#CA8A04"
        stroke-width="1.6"
      />
      <ellipse cx="32.5" cy="136" rx="2" ry="0.9" fill="#FEF9C3" opacity="0.85" />
      <ellipse cx="146" cy="136.8" rx="2.6" ry="1.1" fill="#FEF9C3" opacity="0.85" />

      <!-- Animated breathing + squish body group -->
      <g class="gm-body">
        <!-- Left waving goo arm -->
        <g class="gm-arm-left">
          <path
            d="M52 84 C43 78, 36 62, 26 60 C20 59, 17 66, 22 74 C27 81, 31 86, 31 94 C31 99, 36 101, 38 96 C39 92, 41 91, 47 96 Z"
            fill="#FACC15"
            stroke="#CA8A04"
            stroke-width="2.2"
            stroke-linejoin="round"
          />
          <path
            d="M25 65 C27 67, 29 70, 31 73"
            stroke="#FEF9C3"
            stroke-width="2"
            stroke-linecap="round"
            opacity="0.75"
          />
          <!-- Tiny falling droplet from waving arm -->
          <circle class="gm-drip" cx="34" cy="103" r="2.6" fill="#FACC15" />
        </g>

        <!-- Right resting arm -->
        <path
          class="gm-arm-right"
          d="M128 84 C140 88, 152 99, 148 109 C145 116, 136 114, 129 105 Z"
          fill="#FACC15"
          stroke="#CA8A04"
          stroke-width="2.2"
          stroke-linejoin="round"
        />

        <!-- Main gooey dome + melting puddle hem -->
        <path
          d="M90 22
             C62 22, 48 42, 46 72
             C45 90, 44 109, 35 121
             C30 127, 36 134, 48 133
             C56 132, 60 137, 72 137
             C84 137, 89 133, 98 136
             C108 139, 118 135, 128 134
             C141 134, 149 128, 143 121
             C134 111, 134 91, 133 72
             C131 42, 118 22, 90 22 Z"
          fill="#FACC15"
          stroke="#CA8A04"
          stroke-width="2.4"
          stroke-linejoin="round"
        />

        <!-- Subtle lower puddle depth -->
        <path
          d="M42 124 C50 131, 61 129, 72 132 C84 134, 93 129, 106 132 C119 134, 132 130, 140 124 C139 130, 131 134, 119 134 C108 137, 98 135, 90 134 C79 137, 65 137, 56 133 C45 133, 39 129, 42 124 Z"
          fill="#EAB308"
          opacity="0.7"
        />

        <!-- Front gooey drip ridges -->
        <path
          d="M62 96 C62 108, 56 116, 61 118 C66 119, 67 110, 67 102"
          stroke="#CA8A04"
          stroke-width="1.8"
          stroke-linecap="round"
          fill="#FDE047"
          fill-opacity="0.4"
        />
        <path
          d="M84 102 C84 115, 81 126, 87 127 C93 127, 92 114, 92 104"
          stroke="#CA8A04"
          stroke-width="1.8"
          stroke-linecap="round"
          fill="#FDE047"
          fill-opacity="0.4"
        />
        <path
          d="M112 98 C113 111, 110 120, 116 121 C122 121, 120 110, 119 102"
          stroke="#CA8A04"
          stroke-width="1.8"
          stroke-linecap="round"
          fill="#FDE047"
          fill-opacity="0.4"
        />

        <!-- Glossy specular highlight on dome -->
        <path
          d="M63 45 C68 35, 78 29, 88 28"
          stroke="#FEF9C3"
          stroke-width="5.5"
          stroke-linecap="round"
          opacity="0.88"
        />
        <circle cx="58" cy="54" r="2.6" fill="#FEF9C3" opacity="0.85" />

        <!-- Face -->
        <g class="gm-face">
          <template v-if="!poked">
            <g class="gm-eyes">
              <circle cx="74" cy="69" r="7.5" fill="#09090B" />
              <circle cx="71.6" cy="66.4" r="2.5" fill="#FFFFFF" />
              <circle cx="76.5" cy="71.5" r="1.1" fill="#FFFFFF" opacity="0.85" />

              <circle cx="106" cy="69" r="7.5" fill="#09090B" />
              <circle cx="103.6" cy="66.4" r="2.5" fill="#FFFFFF" />
              <circle cx="108.5" cy="71.5" r="1.1" fill="#FFFFFF" opacity="0.85" />
            </g>
          </template>

          <template v-else>
            <path
              d="M67 71 Q74 62 81 71"
              stroke="#09090B"
              stroke-width="3.2"
              stroke-linecap="round"
              fill="none"
            />
            <path
              d="M99 71 Q106 62 113 71"
              stroke="#09090B"
              stroke-width="3.2"
              stroke-linecap="round"
              fill="none"
            />
          </template>

          <!-- Cute smile -->
          <path
            d="M83.5 76 C84.5 85.5, 95.5 85.5, 96.5 76 C93 77.6, 87 77.6, 83.5 76 Z"
            fill="#09090B"
          />
          <path
            d="M86.5 81.2 C88.5 83.6, 92.5 83.6, 94 81.2 C91.8 79.8, 88.8 79.8, 86.5 81.2 Z"
            fill="#F87171"
          />
        </g>
      </g>
    </svg>
  </button>
</template>

<style scoped>
.gm-stage {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  inline-size: 172px;
  block-size: 148px;
  padding: 0;
  border: 0;
  background: transparent;
  cursor: pointer;
  user-select: none;
}

.gm-svg {
  display: block;
  inline-size: 172px;
  block-size: 148px;
  overflow: visible;
}

/* Gentle breathing squish anchored at puddle base */
.gm-body {
  transform-origin: 90px 134px;
  animation: gm-breathe 4.8s ease-in-out infinite;
}

.gm-stage.is-poked .gm-body {
  animation: gm-poke 0.55s cubic-bezier(0.22, 1.4, 0.36, 1) 1;
}

/* Subtle arm wave */
.gm-arm-left {
  transform-origin: 50px 88px;
  animation: gm-wave 3.4s ease-in-out infinite;
}

/* Periodic blink */
.gm-eyes {
  transform-box: fill-box;
  transform-origin: center;
  animation: gm-blink 4.6s ease-in-out infinite;
}

/* Falling micro-droplet under waving arm */
.gm-drip {
  animation: gm-drip 3.8s ease-in infinite;
}

@keyframes gm-breathe {
  0%,
  100% {
    transform: scale(1, 1);
  }
  50% {
    transform: scale(1.028, 0.972);
  }
}

@keyframes gm-poke {
  0% {
    transform: scale(1, 1);
  }
  28% {
    transform: scale(1.13, 0.84);
  }
  62% {
    transform: scale(0.95, 1.07);
  }
  82% {
    transform: scale(1.03, 0.97);
  }
  100% {
    transform: scale(1, 1);
  }
}

@keyframes gm-wave {
  0%,
  55%,
  100% {
    transform: rotate(0deg);
  }
  66% {
    transform: rotate(-11deg);
  }
  77% {
    transform: rotate(7deg);
  }
  88% {
    transform: rotate(-7deg);
  }
}

@keyframes gm-blink {
  0%,
  92%,
  100% {
    transform: scaleY(1);
  }
  96% {
    transform: scaleY(0.08);
  }
}

@keyframes gm-drip {
  0%,
  65% {
    opacity: 0;
    transform: translateY(0) scale(0.75);
  }
  74% {
    opacity: 1;
    transform: translateY(3px) scale(1);
  }
  96% {
    opacity: 0.9;
    transform: translateY(28px) scale(0.85);
  }
  100% {
    opacity: 0;
    transform: translateY(31px) scale(0.5);
  }
}

@media (prefers-reduced-motion: reduce) {
  .gm-body,
  .gm-arm-left,
  .gm-eyes,
  .gm-drip {
    animation: none !important;
  }
}

@media (max-width: 760px) {
  .gm-stage,
  .gm-svg {
    inline-size: 134px;
    block-size: 116px;
  }
}
</style>
