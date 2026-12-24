#!/usr/bin/env bash
# Requires Icarus Verilog 11 or later; no proprietary ROM or vendor models.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
iv=${IVERILOG:-iverilog}
vvp=${VVP:-vvp}
# IVL_BASE supports a locally extracted (not system-installed) Icarus package.
args=()
if [[ -n ${IVL_BASE:-} ]]; then args+=(-B "$IVL_BASE"); fi
# Test the real Cyclone V RAM model when the Quartus simulation library is available.
# Otherwise use the portable cycle-matched model (no Quartus installation required).
if [[ -n ${ALTERA_MF_SIM:-} ]]; then
    args+=("$ALTERA_MF_SIM")
else
    args+=(-DARM3_PORTABLE_SIM)
fi
# Exercise the real bus decode and IOC in both builds. -i leaves Amber,
# VIDC, IDE and FDC out of this isolated I/O test only.
for arm3 in 0 1; do
    "$iv" "${args[@]}" -g2012 -i -s tb_joysticks -Ptb_joysticks.ARM3_MODE="$arm3" -o "$work/joy" \
        rtl/{archimedes_top,memc,memc_translator,latches,ioc,ioc_irq}.v sim/arm3/tb_joysticks.sv
    "$vvp" "$work/joy"
done
"$iv" "${args[@]}" -g2012 -s tb_arm3_data_ram -o "$work/ram" \
    rtl/amber/arm3_fetch.v sim/arm3/tb_arm3_data_ram.sv
"$vvp" "$work/ram"
"$iv" "${args[@]}" -g2012 -s tb_arm3_fetch -o "$work/fetch" \
    rtl/amber/arm3_fetch.v sim/arm3/tb_arm3_fetch.sv
"$vvp" "$work/fetch"
"$iv" "${args[@]}" -g2012 -Irtl/amber -s tb_arm3_register_bank -o "$work/register_bank" \
    rtl/amber/a23_register_bank.v sim/arm3/{cpu_export_stub.v,tb_arm3_register_bank.sv}
"$vvp" "$work/register_bank"
"$iv" "${args[@]}" -g2012 -Irtl/amber -s tb_arm3_mtrans_address -o "$work/mtrans_address" \
    rtl/amber/a23_execute.v sim/arm3/tb_arm3_mtrans_address.sv
"$vvp" "$work/mtrans_address"
"$iv" "${args[@]}" -g2012 -Irtl/amber -s tb_arm3_core -o "$work/core" \
    rtl/amber/{a23_core,a23_decode,a23_execute,a23_register_bank,a23_multiply,a23_alu,a23_barrel_shift,a23_coprocessor,arm3_fetch}.v \
    rtl/{memc,memc_translator}.v sim/arm3/{cpu_export_stub.v,tb_arm3_core.sv}
"$vvp" "$work/core"
"$iv" "${args[@]}" -g2012 -s tb_memc_sound -o "$work/sound" \
    rtl/{memc,memc_translator}.v sim/arm3/tb_memc_sound.sv
"$vvp" "$work/sound"
"$iv" "${args[@]}" -g2012 -s tb_vidc_sound -o "$work/vidc_sound" \
    rtl/vidc/{vidc_audio,vidc_dmachannel,vidc_async_fifo}.v sim/arm3/tb_vidc_sound.sv
"$vvp" "$work/vidc_sound"
"$iv" "${args[@]}" -g2012 -s tb_arm3_sdram -o "$work/sdram" \
    rtl/sdram.v sim/arm3/{sdram_model.sv,tb_arm3_sdram.sv}
"$vvp" "$work/sdram"
"$vvp" "$work/sdram" +WB_PHASE=2
"$vvp" "$work/sdram" +WB_PHASE=4
"$iv" "${args[@]}" -g2012 -Irtl/amber -s tb_arm3_core -Ptb_arm3_core.REAL_SDRAM=1 -o "$work/core_sdram" \
    rtl/amber/{a23_core,a23_decode,a23_execute,a23_register_bank,a23_multiply,a23_alu,a23_barrel_shift,a23_coprocessor,arm3_fetch}.v \
    rtl/{memc,memc_translator,sdram}.v rtl/vidc/{vidc_dmachannel,vidc_async_fifo}.v \
    sim/arm3/{cpu_export_stub.v,sdram_model.sv,tb_arm3_core.sv}
"$vvp" "$work/core_sdram"
for adds in 2 8 24; do
    "$vvp" "$work/core_sdram" +TIMING_ADDS="$adds" +TIMING_CONTROL=3
    for mode in 0 25 27; do
        "$vvp" "$work/core_sdram" +TIMING_ADDS="$adds" +TIMING_CONTROL=0 +VIDEO_MODE="$mode"
    done
done
"$vvp" "$work/core_sdram" +TIMING_ADDS=8 +TIMING_CONTROL=7
"$vvp" "$work/core_sdram" +TIMING_ADDS=8 +TIMING_CONTROL=3 +VIDEO_MODE=28
"$vvp" "$work/core_sdram" +TIMING_ADDS=8 +TIMING_CONTROL=0 +VIDEO_MODE=28
"$iv" "${args[@]}" -g2012 -s tb_arm3_video_dma -o "$work/video_dma" \
    rtl/{memc,memc_translator,sdram}.v rtl/vidc/{vidc_dmachannel,vidc_async_fifo}.v \
    sim/arm3/{sdram_model.sv,tb_arm3_video_dma.sv}
"$vvp" "$work/video_dma"
"$iv" "${args[@]}" -g2012 -s tb_arm3_display_stress -o "$work/display" \
    rtl/{memc,memc_translator,sdram}.v rtl/vidc/{vidc_dmachannel,vidc_async_fifo}.v \
    sim/arm3/{sdram_model.sv,tb_arm3_display_stress.sv}
for phase in 0 2 4; do
    "$vvp" "$work/display" +WB_PHASE="$phase"
done
"$iv" "${args[@]}" -g2012 -s tb_memc_ram_tail -o "$work/tail" \
    rtl/{memc,memc_translator}.v sim/arm3/tb_memc_ram_tail.sv
"$vvp" "$work/tail"

if [[ ${ARM3_FULL_FRAME:-0} == 1 ]]; then
    for mode in 25 27 28; do
        for adds in 2 8 24; do
            "$vvp" "$work/core_sdram" +TIMING_ADDS="$adds" +TIMING_CONTROL=0 +VIDEO_MODE="$mode" +FULL_FRAME
        done
    done
fi
