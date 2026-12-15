# Minix V3 boot block (the first 1 KiB of the volume): loads
# ZIGDOS.SYS from the root to 0000:8000 and jumps there with
# the drive in DL, as the FAT boot sectors do. The MBR loads
# part 1 with DS:SI = the partition entry; part 1 loads part 2.
# The volume start goes to 0x7C1C, where stage 2 looks for it.
# Needs the BIOS LBA extensions; blocks of 1 to 4 KiB, zones of
# one block, ZIGDOS.SYS within the double-indirect zones.

.code16
.global _start

# From BP = 0x7C00:
.set PART,     0x1C              # dword: the volume start
.set DRIVE,    0x20              # byte
.set BSIZE,    -2                # word: block size
.set SPB,      -4                # word: sectors per block
.set NPTR,     -6                # word: zone numbers per block
.set ITAB,     -10               # dword: first block of the inode table
.set IND_AT,   -14               # dword: block in IND
.set DIND_AT,  -18               # dword: block in DIND
.set LEFT,     -22               # dword: blocks still to read
.set IDX,      -26               # dword: block of the file read next
.set DEST,     -28               # word: segment for the next block
.set TRIES,    -29               # byte

.set DAP,   0x0500               # 16 bytes: disk address packet
.set INODE, 0x0600               # 64 bytes: the inode being read
.set BLK,   0x1000               # 4 KiB: a block
.set IND,   0x2000               # 4 KiB: an indirect block
.set DIND,  0x3000               # 4 KiB: a double-indirect block

_start:
    jmp start
    nop
    .fill 0x3D, 1, 0             # the volume start and drive, at run time

.org 0x40
start:
    cli
    xor %ax, %ax
    mov %ax, %ds
    mov %ax, %es
    mov %ax, %ss
    mov $0x7C00, %bp
    lea -64(%bp), %sp
    sti
    cld
    mov %dl, DRIVE(%bp)
    mov 8(%si), %eax             # the entry from the MBR: its first sector
    mov %eax, PART(%bp)
    mov $0x41, %ah               # LBA extensions?
    mov $0x55AA, %bx
    int $0x13
    jc no_lba
    cmp $0xAA55, %bx
    jne no_lba
    mov PART(%bp), %eax          # part 2:
    inc %eax
    mov $1, %cx
    mov $0x7E00, %bx
    call read
    jmp part2
no_lba:
    mov $no_lba_msg, %si
    jmp fatal

# CX sectors from EAX (counted from the disk start) to ES:BX;
# keeps all registers
read:
    pushal
    movw $16, DAP
    mov %cx, DAP + 2
    mov %bx, DAP + 4
    mov %es, DAP + 6
    mov %eax, DAP + 8
    movl $0, DAP + 12
    movb $5, TRIES(%bp)
1:  mov $DAP, %si
    mov $0x42, %ah
    mov DRIVE(%bp), %dl
    int $0x13
    jnc 2f
    xor %ah, %ah                 # reset the drive and try again
    int $0x13
    decb TRIES(%bp)
    jnz 1b
    mov $disk_msg, %si
    jmp fatal
2:  popal
    ret

fatal:
    lodsb
    or %al, %al
    jz 1f
    mov $0x0E, %ah
    xor %bx, %bx
    int $0x10
    jmp fatal
1:  jmp 1b

no_lba_msg: .asciz "No LBA"
disk_msg:   .asciz "Disk error"

.org 510
.word 0xAA55

# PART 2

part2:
    mov PART(%bp), %eax          # the superblock: byte 1024
    add $2, %eax
    mov $2, %cx
    mov $BLK, %bx
    call read
    cmpw $0x4D5A, BLK + 24       # s_magic of Minix V3
    jne not_minix
    mov BLK + 28, %ax            # s_block_size
    mov %ax, BSIZE(%bp)
    shr $9, %ax
    mov %ax, SPB(%bp)
    mov BSIZE(%bp), %ax
    shr $2, %ax
    mov %ax, NPTR(%bp)
    movzwl BLK + 6, %eax         # 2 + s_imap_blocks + s_zmap_blocks
    movzwl BLK + 8, %ecx
    add %ecx, %eax
    add $2, %eax
    mov %eax, ITAB(%bp)
    orl $-1, IND_AT(%bp)
    orl $-1, DIND_AT(%bp)

    # "ZIGDOS.SYS" in the root (inode 1), 64-byte entries:
    mov $1, %eax
    call get_inode
dir_block:
    cmpl $0, LEFT(%bp)
    je no_file
    mov IDX(%bp), %eax
    call map
    mov $BLK, %bx
    call read_block
    mov $BLK, %di
1:  cmpl $0, (%di)
    je 2f
    push %di
    add $4, %di
    mov $name, %si
    mov $11, %cx
    repe cmpsb
    pop %di
    je found
2:  add $64, %di
    mov %di, %ax
    sub $BLK, %ax
    cmp BSIZE(%bp), %ax
    jb 1b
    incl IDX(%bp)
    decl LEFT(%bp)
    jmp dir_block
no_file:
    mov $no_file_msg, %si
    jmp fatal
not_minix:
    mov $not_minix_msg, %si
    jmp fatal

found:
    mov (%di), %eax
    call get_inode
    movw $0x0800, DEST(%bp)
load:
    cmpl $0, LEFT(%bp)
    je start_it
    mov IDX(%bp), %eax
    call map
    mov DEST(%bp), %es
    xor %bx, %bx
    call read_block
    push %ds
    pop %es
    mov BSIZE(%bp), %ax
    shr $4, %ax
    add %ax, DEST(%bp)
    incl IDX(%bp)
    decl LEFT(%bp)
    jmp load
start_it:
    mov DRIVE(%bp), %dl
    ljmp $0, $0x8000

# Inode EAX to INODE; LEFT its blocks, IDX 0
get_inode:
    dec %eax
    shl $6, %eax
    xor %edx, %edx
    movzwl BSIZE(%bp), %ecx
    div %ecx                     # EAX: block in the table, EDX: offset
    add ITAB(%bp), %eax
    push %dx
    mov $BLK, %bx
    call read_block
    pop %si
    add $BLK, %si
    mov $INODE, %di
    mov $32, %cx
    rep movsw
    mov INODE + 8, %eax          # i_size, in whole blocks
    movzwl BSIZE(%bp), %ecx
    add %ecx, %eax
    dec %eax
    xor %edx, %edx
    div %ecx
    mov %eax, LEFT(%bp)
    movl $0, IDX(%bp)
    ret

# Block EAX of the volume to ES:BX
read_block:
    pushal
    movzwl SPB(%bp), %ecx
    mul %ecx
    add PART(%bp), %eax
    call read
    popal
    ret

# Block EAX of the file in INODE -> EAX, the volume block:
# 7 direct zones, then single and double indirect
map:
    cmp $7, %eax
    jae 1f
    mov INODE + 24(,%eax,4), %eax
    ret
1:  sub $7, %eax
    movzwl NPTR(%bp), %ecx
    cmp %ecx, %eax
    jae 2f
    push %eax
    mov INODE + 52, %eax
    mov $IND, %bx
    lea IND_AT(%bp), %si
    call cached
    pop %eax
    mov IND(,%eax,4), %eax
    ret
2:  sub %ecx, %eax
    xor %edx, %edx
    div %ecx                     # EAX: entry in DIND, EDX: in IND
    push %edx
    push %eax
    mov INODE + 56, %eax
    mov $DIND, %bx
    lea DIND_AT(%bp), %si
    call cached
    pop %eax
    mov DIND(,%eax,4), %eax
    mov $IND, %bx
    lea IND_AT(%bp), %si
    call cached
    pop %eax
    mov IND(,%eax,4), %eax
    ret

# Block EAX to BX unless (SI) says it is there
cached:
    cmp (%si), %eax
    je 1f
    mov %eax, (%si)
    call read_block
1:  ret

name:          .asciz "ZIGDOS.SYS"
no_file_msg:   .asciz "No ZIGDOS.SYS"
not_minix_msg: .asciz "Not Minix 3"

.org 1022                        # fails to assemble if part 2 is too big
.word 0xAA55
