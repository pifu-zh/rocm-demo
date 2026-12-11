
/home/zhuo/workspace/src/rocm-demo/demos/emulation/lds_partial_drain/results/isa/gfx1030.co:	file format elf64-amdgpu
	.amdgcn_target "amdgcn-amd-amdhsa-unknown-gfx1030"

Disassembly of section .text:

0000000000002200 <_Z8k_serialPKfPfii>:
	s_clause 0x1                                               // 000000002200: BFA10001
	s_load_dwordx2 s[12:13], s[4:5], 0x10                      // 000000002204: F4040302 FA000010
	s_load_dwordx4 s[0:3], s[4:5], null                        // 00000000220C: F4080002 FA000000
	v_add_nc_u32_e32 v1, 1, v0                                 // 000000002214: 4A020081
	v_cvt_f32_ubyte0_e32 v1, v1                                // 000000002218: 7E022301
	v_mul_f32_e32 v1, 0x358637bd, v1                           // 00000000221C: 100202FF 358637BD
	s_waitcnt lgkmcnt(0)                                       // 000000002224: BF8CC07F
	s_cmp_lt_i32 s12, 1                                        // 000000002228: BF04810C
	s_cbranch_scc1 45                                          // 00000000222C: BF85002D <_Z8k_serialPKfPfii+0xe4>
	s_and_b32 s1, s1, 0xffff                                   // 000000002230: 8701FF01 0000FFFF
	v_lshlrev_b32_e32 v2, 2, v0                                // 000000002238: 34040082
	s_cmp_gt_i32 s13, 0                                        // 00000000223C: BF02800D
	s_mov_b32 s11, 0x31014000                                  // 000000002240: BE8B03FF 31014000
	s_mov_b32 s10, -1                                          // 000000002248: BE8A03C1
	s_mov_b32 s4, 0                                            // 00000000224C: BE840380
	s_cselect_b32 s5, -1, 0                                    // 000000002250: 850580C1
	s_mov_b32 s8, s0                                           // 000000002254: BE880300
	s_mov_b32 s9, s1                                           // 000000002258: BE890301
	s_mov_b32 m0, 0                                            // 00000000225C: BEFC0380
	s_inst_prefetch 0x1                                        // 000000002260: BFA00001
	s_branch 9                                                 // 000000002264: BF820009 <_Z8k_serialPKfPfii+0x8c>
	s_nop 0                                                    // 000000002268: BF800000
	s_nop 0                                                    // 00000000226C: BF800000
	s_nop 0                                                    // 000000002270: BF800000
	s_nop 0                                                    // 000000002274: BF800000
	s_nop 0                                                    // 000000002278: BF800000
	s_nop 0                                                    // 00000000227C: BF800000
	s_add_i32 s4, s4, 1                                        // 000000002280: 81048104
	s_cmp_eq_u32 s4, s12                                       // 000000002284: BF060C04
	s_cbranch_scc1 22                                          // 000000002288: BF850016 <_Z8k_serialPKfPfii+0xe4>
	v_lshl_or_b32 v3, s4, 7, v2                                // 00000000228C: D76F0003 04090E04
	s_and_b32 s0, s5, exec_lo                                  // 000000002294: 87007E05
	s_cselect_b32 s0, 1, 0                                     // 000000002298: 85008081
	s_cmp_lg_u32 s0, 1                                         // 00000000229C: BF078100
	buffer_load_dword v3, s[8:11], 0 offen lds                 // 0000000022A0: E0311000 80020003
	s_waitcnt vmcnt(0)                                         // 0000000022A8: BF8C3F70
	s_cbranch_scc1 65524                                       // 0000000022AC: BF85FFF4 <_Z8k_serialPKfPfii+0x80>
	ds_read_b32 v4, v2                                         // 0000000022B0: D8D80000 04000002
	s_mov_b32 s0, s13                                          // 0000000022B8: BE80030D
	s_waitcnt lgkmcnt(0)                                       // 0000000022BC: BF8CC07F
	v_add_f32_e32 v3, 0x33d6bf95, v4                           // 0000000022C0: 060608FF 33D6BF95
	v_mul_f32_e32 v4, 0.5, v4                                  // 0000000022C8: 100808F0
	v_fma_f32 v1, v1, v3, v4                                   // 0000000022CC: D54B0001 04120701
	s_add_i32 s0, s0, -1                                       // 0000000022D4: 8100C100
	s_cmp_eq_u32 s0, 0                                         // 0000000022D8: BF068000
	s_cbranch_scc0 65531                                       // 0000000022DC: BF84FFFB <_Z8k_serialPKfPfii+0xcc>
	s_branch 65511                                             // 0000000022E0: BF82FFE7 <_Z8k_serialPKfPfii+0x80>
	s_inst_prefetch 0x2                                        // 0000000022E4: BFA00002
	v_lshl_or_b32 v2, s6, 5, v0                                // 0000000022E8: D76F0002 04010A06
	v_mov_b32_e32 v3, 0                                        // 0000000022F0: 7E060280
	v_lshlrev_b64 v[2:3], 2, v[2:3]                            // 0000000022F4: D6FF0002 02020482
	v_add_co_u32 v2, vcc_lo, s2, v2                            // 0000000022FC: D70F6A02 02020402
	v_add_co_ci_u32_e64 v3, null, s3, v3, vcc_lo               // 000000002304: D5287D03 01AA0603
	global_store_dword v[2:3], v1, off                         // 00000000230C: DC708000 007D0102
	s_endpgm                                                   // 000000002314: BF810000
	s_code_end                                                 // 000000002318: BF9F0000
	s_code_end                                                 // 00000000231C: BF9F0000
	s_code_end                                                 // 000000002320: BF9F0000
	s_code_end                                                 // 000000002324: BF9F0000
	s_code_end                                                 // 000000002328: BF9F0000
	s_code_end                                                 // 00000000232C: BF9F0000
	s_code_end                                                 // 000000002330: BF9F0000
	s_code_end                                                 // 000000002334: BF9F0000
	s_code_end                                                 // 000000002338: BF9F0000
	s_code_end                                                 // 00000000233C: BF9F0000
	s_code_end                                                 // 000000002340: BF9F0000
	s_code_end                                                 // 000000002344: BF9F0000
	s_code_end                                                 // 000000002348: BF9F0000
	s_code_end                                                 // 00000000234C: BF9F0000
	s_code_end                                                 // 000000002350: BF9F0000
	s_code_end                                                 // 000000002354: BF9F0000
	s_code_end                                                 // 000000002358: BF9F0000
	s_code_end                                                 // 00000000235C: BF9F0000
	s_code_end                                                 // 000000002360: BF9F0000
	s_code_end                                                 // 000000002364: BF9F0000
	s_code_end                                                 // 000000002368: BF9F0000
	s_code_end                                                 // 00000000236C: BF9F0000
	s_code_end                                                 // 000000002370: BF9F0000
	s_code_end                                                 // 000000002374: BF9F0000
	s_code_end                                                 // 000000002378: BF9F0000
	s_code_end                                                 // 00000000237C: BF9F0000
	s_code_end                                                 // 000000002380: BF9F0000
	s_code_end                                                 // 000000002384: BF9F0000
	s_code_end                                                 // 000000002388: BF9F0000
	s_code_end                                                 // 00000000238C: BF9F0000
	s_code_end                                                 // 000000002390: BF9F0000
	s_code_end                                                 // 000000002394: BF9F0000
	s_code_end                                                 // 000000002398: BF9F0000
	s_code_end                                                 // 00000000239C: BF9F0000
	s_code_end                                                 // 0000000023A0: BF9F0000
	s_code_end                                                 // 0000000023A4: BF9F0000
	s_code_end                                                 // 0000000023A8: BF9F0000
	s_code_end                                                 // 0000000023AC: BF9F0000
	s_code_end                                                 // 0000000023B0: BF9F0000
	s_code_end                                                 // 0000000023B4: BF9F0000
	s_code_end                                                 // 0000000023B8: BF9F0000
	s_code_end                                                 // 0000000023BC: BF9F0000
	s_code_end                                                 // 0000000023C0: BF9F0000
	s_code_end                                                 // 0000000023C4: BF9F0000
	s_code_end                                                 // 0000000023C8: BF9F0000
	s_code_end                                                 // 0000000023CC: BF9F0000
	s_code_end                                                 // 0000000023D0: BF9F0000
	s_code_end                                                 // 0000000023D4: BF9F0000
	s_code_end                                                 // 0000000023D8: BF9F0000
	s_code_end                                                 // 0000000023DC: BF9F0000
	s_code_end                                                 // 0000000023E0: BF9F0000
	s_code_end                                                 // 0000000023E4: BF9F0000
	s_code_end                                                 // 0000000023E8: BF9F0000
	s_code_end                                                 // 0000000023EC: BF9F0000
	s_code_end                                                 // 0000000023F0: BF9F0000
	s_code_end                                                 // 0000000023F4: BF9F0000
	s_code_end                                                 // 0000000023F8: BF9F0000
	s_code_end                                                 // 0000000023FC: BF9F0000

0000000000002400 <_Z6k_pipeILi2EEvPKfPfii>:
	s_load_dwordx4 s[0:3], s[4:5], null                        // 000000002400: F4080002 FA000000
	v_lshlrev_b32_e32 v1, 2, v0                                // 000000002408: 34020082
	s_mov_b32 s11, 0x31014000                                  // 00000000240C: BE8B03FF 31014000
	s_mov_b32 s10, -1                                          // 000000002414: BE8A03C1
	s_mov_b32 m0, 0                                            // 000000002418: BEFC0380
	s_load_dwordx2 s[4:5], s[4:5], 0x10                        // 00000000241C: F4040102 FA000010
	v_add_nc_u32_e32 v2, 1, v0                                 // 000000002424: 4A040081
	v_cvt_f32_ubyte0_e32 v2, v2                                // 000000002428: 7E042302
	v_mul_f32_e32 v2, 0x358637bd, v2                           // 00000000242C: 100404FF 358637BD
	s_waitcnt lgkmcnt(0)                                       // 000000002434: BF8CC07F
	s_and_b32 s9, s1, 0xffff                                   // 000000002438: 8709FF01 0000FFFF
	s_mov_b32 s8, s0                                           // 000000002440: BE880300
	buffer_load_dword v1, s[8:11], 0 offen lds                 // 000000002444: E0311000 80020001
	s_mov_b32 s8, 0                                            // 00000000244C: BE880380
	s_cmp_lt_i32 s4, 1                                         // 000000002450: BF048104
	s_cbranch_scc1 46                                          // 000000002454: BF85002E <_Z6k_pipeILi2EEvPKfPfii+0x110>
	s_cmp_gt_i32 s5, 0                                         // 000000002458: BF028005
	s_cselect_b32 s1, -1, 0                                    // 00000000245C: 850180C1
	s_branch 3                                                 // 000000002460: BF820003 <_Z6k_pipeILi2EEvPKfPfii+0x70>
	s_cmp_lg_u32 s7, s4                                        // 000000002464: BF070407
	s_mov_b32 s8, s7                                           // 000000002468: BE880307
	s_cbranch_scc0 40                                          // 00000000246C: BF840028 <_Z6k_pipeILi2EEvPKfPfii+0x110>
	s_add_i32 s7, s8, 1                                        // 000000002470: 81078108
	s_mov_b32 s13, -1                                          // 000000002474: BE8D03C1
	s_cmp_ge_i32 s7, s4                                        // 000000002478: BF030407
	s_cbranch_scc0 2                                           // 00000000247C: BF840002 <_Z6k_pipeILi2EEvPKfPfii+0x88>
	s_waitcnt vmcnt(0)                                         // 000000002480: BF8C3F70
	s_mov_b32 s13, 0                                           // 000000002484: BE8D0380
	s_and_b32 s12, s8, 1                                       // 000000002488: 870C8108
	s_and_b32 s8, s13, exec_lo                                 // 00000000248C: 87087E0D
	s_cselect_b32 s8, 1, 0                                     // 000000002490: 85088081
	s_cmp_lg_u32 s8, 1                                         // 000000002494: BF078108
	s_cbranch_scc1 9                                           // 000000002498: BF850009 <_Z6k_pipeILi2EEvPKfPfii+0xc0>
	v_lshl_or_b32 v3, s7, 7, v1                                // 00000000249C: D76F0003 04050E07
	s_xor_b32 s8, s12, 1                                       // 0000000024A4: 8908810C
	s_mul_i32 m0, s8, 0x84                                     // 0000000024A8: 937CFF08 00000084
	s_mov_b32 s8, s0                                           // 0000000024B0: BE880300
	buffer_load_dword v3, s[8:11], 0 offen lds                 // 0000000024B4: E0311000 80020003
	s_waitcnt vmcnt(0)                                         // 0000000024BC: BF8C3F70
	s_and_b32 s8, s1, exec_lo                                  // 0000000024C0: 87087E01
	s_cselect_b32 s8, 1, 0                                     // 0000000024C4: 85088081
	s_cmp_lg_u32 s8, 1                                         // 0000000024C8: BF078108
	s_cbranch_scc1 65509                                       // 0000000024CC: BF85FFE5 <_Z6k_pipeILi2EEvPKfPfii+0x64>
	v_mad_u64_u32 v[3:4], null, 0x84, s12, v[1:2]              // 0000000024D0: D5767D03 040418FF 00000084
	s_mov_b32 s8, s5                                           // 0000000024DC: BE880305
	ds_read_b32 v4, v3                                         // 0000000024E0: D8D80000 04000003
	s_waitcnt lgkmcnt(0)                                       // 0000000024E8: BF8CC07F
	v_add_f32_e32 v3, 0x33d6bf95, v4                           // 0000000024EC: 060608FF 33D6BF95
	v_mul_f32_e32 v4, 0.5, v4                                  // 0000000024F4: 100808F0
	v_fma_f32 v2, v2, v3, v4                                   // 0000000024F8: D54B0002 04120702
	s_add_i32 s8, s8, -1                                       // 000000002500: 8108C108
	s_cmp_eq_u32 s8, 0                                         // 000000002504: BF068008
	s_cbranch_scc0 65531                                       // 000000002508: BF84FFFB <_Z6k_pipeILi2EEvPKfPfii+0xf8>
	s_branch 65493                                             // 00000000250C: BF82FFD5 <_Z6k_pipeILi2EEvPKfPfii+0x64>
	v_lshl_or_b32 v0, s6, 5, v0                                // 000000002510: D76F0000 04010A06
	v_mov_b32_e32 v1, 0                                        // 000000002518: 7E020280
	v_lshlrev_b64 v[0:1], 2, v[0:1]                            // 00000000251C: D6FF0000 02020082
	v_add_co_u32 v0, vcc_lo, s2, v0                            // 000000002524: D70F6A00 02020002
	v_add_co_ci_u32_e64 v1, null, s3, v1, vcc_lo               // 00000000252C: D5287D01 01AA0203
	global_store_dword v[0:1], v2, off                         // 000000002534: DC708000 007D0200
	s_endpgm                                                   // 00000000253C: BF810000
		...

0000000000002600 <_Z6k_pipeILi1EEvPKfPfii>:
	s_load_dwordx4 s[0:3], s[4:5], null                        // 000000002600: F4080002 FA000000
	v_lshlrev_b32_e32 v1, 2, v0                                // 000000002608: 34020082
	s_mov_b32 s11, 0x31014000                                  // 00000000260C: BE8B03FF 31014000
	s_mov_b32 s10, -1                                          // 000000002614: BE8A03C1
	s_mov_b32 m0, 0                                            // 000000002618: BEFC0380
	s_load_dwordx2 s[4:5], s[4:5], 0x10                        // 00000000261C: F4040102 FA000010
	v_add_nc_u32_e32 v2, 1, v0                                 // 000000002624: 4A040081
	v_cvt_f32_ubyte0_e32 v2, v2                                // 000000002628: 7E042302
	v_mul_f32_e32 v2, 0x358637bd, v2                           // 00000000262C: 100404FF 358637BD
	s_waitcnt lgkmcnt(0)                                       // 000000002634: BF8CC07F
	s_and_b32 s9, s1, 0xffff                                   // 000000002638: 8709FF01 0000FFFF
	s_mov_b32 s8, s0                                           // 000000002640: BE880300
	buffer_load_dword v1, s[8:11], 0 offen lds                 // 000000002644: E0311000 80020001
	s_mov_b32 s8, 0                                            // 00000000264C: BE880380
	s_cmp_lt_i32 s4, 1                                         // 000000002650: BF048104
	s_cbranch_scc1 46                                          // 000000002654: BF85002E <_Z6k_pipeILi1EEvPKfPfii+0x110>
	s_cmp_gt_i32 s5, 0                                         // 000000002658: BF028005
	s_cselect_b32 s1, -1, 0                                    // 00000000265C: 850180C1
	s_branch 3                                                 // 000000002660: BF820003 <_Z6k_pipeILi1EEvPKfPfii+0x70>
	s_cmp_lg_u32 s7, s4                                        // 000000002664: BF070407
	s_mov_b32 s8, s7                                           // 000000002668: BE880307
	s_cbranch_scc0 40                                          // 00000000266C: BF840028 <_Z6k_pipeILi1EEvPKfPfii+0x110>
	s_add_i32 s7, s8, 1                                        // 000000002670: 81078108
	s_mov_b32 s13, -1                                          // 000000002674: BE8D03C1
	s_cmp_ge_i32 s7, s4                                        // 000000002678: BF030407
	s_cbranch_scc0 2                                           // 00000000267C: BF840002 <_Z6k_pipeILi1EEvPKfPfii+0x88>
	s_waitcnt vmcnt(0)                                         // 000000002680: BF8C3F70
	s_mov_b32 s13, 0                                           // 000000002684: BE8D0380
	s_and_b32 s12, s8, 1                                       // 000000002688: 870C8108
	s_and_b32 s8, s13, exec_lo                                 // 00000000268C: 87087E0D
	s_cselect_b32 s8, 1, 0                                     // 000000002690: 85088081
	s_cmp_lg_u32 s8, 1                                         // 000000002694: BF078108
	s_cbranch_scc1 9                                           // 000000002698: BF850009 <_Z6k_pipeILi1EEvPKfPfii+0xc0>
	v_lshl_or_b32 v3, s7, 7, v1                                // 00000000269C: D76F0003 04050E07
	s_xor_b32 s8, s12, 1                                       // 0000000026A4: 8908810C
	s_mul_i32 m0, s8, 0x84                                     // 0000000026A8: 937CFF08 00000084
	s_mov_b32 s8, s0                                           // 0000000026B0: BE880300
	buffer_load_dword v3, s[8:11], 0 offen lds                 // 0000000026B4: E0311000 80020003
	s_waitcnt vmcnt(1)                                         // 0000000026BC: BF8C3F71
	s_and_b32 s8, s1, exec_lo                                  // 0000000026C0: 87087E01
	s_cselect_b32 s8, 1, 0                                     // 0000000026C4: 85088081
	s_cmp_lg_u32 s8, 1                                         // 0000000026C8: BF078108
	s_cbranch_scc1 65509                                       // 0000000026CC: BF85FFE5 <_Z6k_pipeILi1EEvPKfPfii+0x64>
	v_mad_u64_u32 v[3:4], null, 0x84, s12, v[1:2]              // 0000000026D0: D5767D03 040418FF 00000084
	s_mov_b32 s8, s5                                           // 0000000026DC: BE880305
	ds_read_b32 v4, v3                                         // 0000000026E0: D8D80000 04000003
	s_waitcnt lgkmcnt(0)                                       // 0000000026E8: BF8CC07F
	v_add_f32_e32 v3, 0x33d6bf95, v4                           // 0000000026EC: 060608FF 33D6BF95
	v_mul_f32_e32 v4, 0.5, v4                                  // 0000000026F4: 100808F0
	v_fma_f32 v2, v2, v3, v4                                   // 0000000026F8: D54B0002 04120702
	s_add_i32 s8, s8, -1                                       // 000000002700: 8108C108
	s_cmp_eq_u32 s8, 0                                         // 000000002704: BF068008
	s_cbranch_scc0 65531                                       // 000000002708: BF84FFFB <_Z6k_pipeILi1EEvPKfPfii+0xf8>
	s_branch 65493                                             // 00000000270C: BF82FFD5 <_Z6k_pipeILi1EEvPKfPfii+0x64>
	v_lshl_or_b32 v0, s6, 5, v0                                // 000000002710: D76F0000 04010A06
	v_mov_b32_e32 v1, 0                                        // 000000002718: 7E020280
	v_lshlrev_b64 v[0:1], 2, v[0:1]                            // 00000000271C: D6FF0000 02020082
	v_add_co_u32 v0, vcc_lo, s2, v0                            // 000000002724: D70F6A00 02020002
	v_add_co_ci_u32_e64 v1, null, s3, v1, vcc_lo               // 00000000272C: D5287D01 01AA0203
	global_store_dword v[0:1], v2, off                         // 000000002734: DC708000 007D0200
	s_endpgm                                                   // 00000000273C: BF810000
		...

0000000000002800 <_Z6k_pipeILi0EEvPKfPfii>:
	s_load_dwordx4 s[0:3], s[4:5], null                        // 000000002800: F4080002 FA000000
	v_lshlrev_b32_e32 v1, 2, v0                                // 000000002808: 34020082
	s_mov_b32 s11, 0x31014000                                  // 00000000280C: BE8B03FF 31014000
	s_mov_b32 s10, -1                                          // 000000002814: BE8A03C1
	s_mov_b32 m0, 0                                            // 000000002818: BEFC0380
	s_load_dwordx2 s[4:5], s[4:5], 0x10                        // 00000000281C: F4040102 FA000010
	v_add_nc_u32_e32 v2, 1, v0                                 // 000000002824: 4A040081
	v_cvt_f32_ubyte0_e32 v2, v2                                // 000000002828: 7E042302
	v_mul_f32_e32 v2, 0x358637bd, v2                           // 00000000282C: 100404FF 358637BD
	s_waitcnt lgkmcnt(0)                                       // 000000002834: BF8CC07F
	s_and_b32 s9, s1, 0xffff                                   // 000000002838: 8709FF01 0000FFFF
	s_mov_b32 s8, s0                                           // 000000002840: BE880300
	buffer_load_dword v1, s[8:11], 0 offen lds                 // 000000002844: E0311000 80020001
	s_mov_b32 s8, 0                                            // 00000000284C: BE880380
	s_cmp_lt_i32 s4, 1                                         // 000000002850: BF048104
	s_cbranch_scc1 52                                          // 000000002854: BF850034 <_Z6k_pipeILi0EEvPKfPfii+0x128>
	s_cmp_gt_i32 s5, 0                                         // 000000002858: BF028005
	s_cselect_b32 s1, -1, 0                                    // 00000000285C: 850180C1
	s_inst_prefetch 0x1                                        // 000000002860: BFA00001
	s_branch 9                                                 // 000000002864: BF820009 <_Z6k_pipeILi0EEvPKfPfii+0x8c>
	s_nop 0                                                    // 000000002868: BF800000
	s_nop 0                                                    // 00000000286C: BF800000
	s_nop 0                                                    // 000000002870: BF800000
	s_nop 0                                                    // 000000002874: BF800000
	s_nop 0                                                    // 000000002878: BF800000
	s_nop 0                                                    // 00000000287C: BF800000
	s_cmp_lg_u32 s7, s4                                        // 000000002880: BF070407
	s_mov_b32 s8, s7                                           // 000000002884: BE880307
	s_cbranch_scc0 39                                          // 000000002888: BF840027 <_Z6k_pipeILi0EEvPKfPfii+0x128>
	s_add_i32 s7, s8, 1                                        // 00000000288C: 81078108
	s_mov_b32 s13, -1                                          // 000000002890: BE8D03C1
	s_cmp_ge_i32 s7, s4                                        // 000000002894: BF030407
	s_cbranch_scc0 2                                           // 000000002898: BF840002 <_Z6k_pipeILi0EEvPKfPfii+0xa4>
	s_waitcnt vmcnt(0)                                         // 00000000289C: BF8C3F70
	s_mov_b32 s13, 0                                           // 0000000028A0: BE8D0380
	s_and_b32 s12, s8, 1                                       // 0000000028A4: 870C8108
	s_and_b32 s8, s13, exec_lo                                 // 0000000028A8: 87087E0D
	s_cselect_b32 s8, 1, 0                                     // 0000000028AC: 85088081
	s_cmp_lg_u32 s8, 1                                         // 0000000028B0: BF078108
	s_cbranch_scc1 8                                           // 0000000028B4: BF850008 <_Z6k_pipeILi0EEvPKfPfii+0xd8>
	v_lshl_or_b32 v3, s7, 7, v1                                // 0000000028B8: D76F0003 04050E07
	s_xor_b32 s8, s12, 1                                       // 0000000028C0: 8908810C
	s_mul_i32 m0, s8, 0x84                                     // 0000000028C4: 937CFF08 00000084
	s_mov_b32 s8, s0                                           // 0000000028CC: BE880300
	buffer_load_dword v3, s[8:11], 0 offen lds                 // 0000000028D0: E0311000 80020003
	s_and_b32 s8, s1, exec_lo                                  // 0000000028D8: 87087E01
	s_cselect_b32 s8, 1, 0                                     // 0000000028DC: 85088081
	s_cmp_lg_u32 s8, 1                                         // 0000000028E0: BF078108
	s_cbranch_scc1 65510                                       // 0000000028E4: BF85FFE6 <_Z6k_pipeILi0EEvPKfPfii+0x80>
	v_mad_u64_u32 v[3:4], null, 0x84, s12, v[1:2]              // 0000000028E8: D5767D03 040418FF 00000084
	s_mov_b32 s8, s5                                           // 0000000028F4: BE880305
	ds_read_b32 v4, v3                                         // 0000000028F8: D8D80000 04000003
	s_waitcnt lgkmcnt(0)                                       // 000000002900: BF8CC07F
	v_add_f32_e32 v3, 0x33d6bf95, v4                           // 000000002904: 060608FF 33D6BF95
	v_mul_f32_e32 v4, 0.5, v4                                  // 00000000290C: 100808F0
	v_fma_f32 v2, v2, v3, v4                                   // 000000002910: D54B0002 04120702
	s_add_i32 s8, s8, -1                                       // 000000002918: 8108C108
	s_cmp_eq_u32 s8, 0                                         // 00000000291C: BF068008
	s_cbranch_scc0 65531                                       // 000000002920: BF84FFFB <_Z6k_pipeILi0EEvPKfPfii+0x110>
	s_branch 65494                                             // 000000002924: BF82FFD6 <_Z6k_pipeILi0EEvPKfPfii+0x80>
	s_inst_prefetch 0x2                                        // 000000002928: BFA00002
	v_lshl_or_b32 v0, s6, 5, v0                                // 00000000292C: D76F0000 04010A06
	v_mov_b32_e32 v1, 0                                        // 000000002934: 7E020280
	v_lshlrev_b64 v[0:1], 2, v[0:1]                            // 000000002938: D6FF0000 02020082
	v_add_co_u32 v0, vcc_lo, s2, v0                            // 000000002940: D70F6A00 02020002
	v_add_co_ci_u32_e64 v1, null, s3, v1, vcc_lo               // 000000002948: D5287D01 01AA0203
	global_store_dword v[0:1], v2, off                         // 000000002950: DC708000 007D0200
	s_endpgm                                                   // 000000002958: BF810000
