# Board DDR3 pin map supplied for the XC7A100T FGG484 board.
# Each entry is {PACKAGE_PIN IOSTANDARD IN_TERM SLEW}.
# CS is intentionally absent: the single-device configuration disables chip
# select in the MIG project, and dq[11] occupies the otherwise conflicting G3.
set ::ddr3_pinmap [dict create \
    ddr3_addr\[0\]  {P1 SSTL15 {} FAST} \
    ddr3_addr\[1\]  {M6 SSTL15 {} FAST} \
    ddr3_addr\[2\]  {K3 SSTL15 {} FAST} \
    ddr3_addr\[3\]  {K4 SSTL15 {} FAST} \
    ddr3_addr\[4\]  {M5 SSTL15 {} FAST} \
    ddr3_addr\[5\]  {J6 SSTL15 {} FAST} \
    ddr3_addr\[6\]  {N2 SSTL15 {} FAST} \
    ddr3_addr\[7\]  {K6 SSTL15 {} FAST} \
    ddr3_addr\[8\]  {P2 SSTL15 {} FAST} \
    ddr3_addr\[9\]  {L1 SSTL15 {} FAST} \
    ddr3_addr\[10\] {M2 SSTL15 {} FAST} \
    ddr3_addr\[11\] {P6 SSTL15 {} FAST} \
    ddr3_addr\[12\] {L4 SSTL15 {} FAST} \
    ddr3_addr\[13\] {L5 SSTL15 {} FAST} \
    ddr3_addr\[14\] {N5 SSTL15 {} FAST} \
    ddr3_ba\[0\]     {J4 SSTL15 {} FAST} \
    ddr3_ba\[1\]     {R1 SSTL15 {} FAST} \
    ddr3_ba\[2\]     {M1 SSTL15 {} FAST} \
    ddr3_ras_n       {M3 SSTL15 {} FAST} \
    ddr3_cas_n       {N3 SSTL15 {} FAST} \
    ddr3_we_n        {L6 SSTL15 {} FAST} \
    ddr3_reset_n     {F4 LVCMOS15 {} FAST} \
    ddr3_cke\[0\]    {N4 SSTL15 {} FAST} \
    ddr3_odt\[0\]    {L3 SSTL15 {} FAST} \
    ddr3_dm\[0\]     {E2 SSTL15 {} FAST} \
    ddr3_dm\[1\]     {H3 SSTL15 {} FAST} \
    ddr3_dqs_p\[0\]  {E1 DIFF_SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dqs_p\[1\]  {K2 DIFF_SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dqs_n\[0\]  {D1 DIFF_SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dqs_n\[1\]  {J2 DIFF_SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_ck_p\[0\]   {P5 DIFF_SSTL15 {} FAST} \
    ddr3_ck_n\[0\]   {P4 DIFF_SSTL15 {} FAST} \
    ddr3_dq\[0\]     {B2 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[1\]     {F1 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[2\]     {B1 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[3\]     {D2 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[4\]     {C2 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[5\]     {F3 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[6\]     {A1 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[7\]     {G1 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[8\]     {J5 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[9\]     {G2 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[10\]    {K1 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[11\]    {G3 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[12\]    {H2 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[13\]    {H5 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[14\]    {J1 SSTL15 UNTUNED_SPLIT_50 FAST} \
    ddr3_dq\[15\]    {H4 SSTL15 UNTUNED_SPLIT_50 FAST}]
