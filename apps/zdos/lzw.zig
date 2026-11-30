// GIF'S LZW: a frame's image data (its sub-blocks joined) into one
// colour index a pixel; output's length is the frame's pixel count
const Error = error{InvalidGif};

pub fn decode(data: []const u8, minimum_code_size: u8, output: []u8) Error!void {
    const clear_code: u16 = @as(u16, 1) << @intCast(minimum_code_size);
    const end_code = clear_code + 1;
    var prefixes: [4096]u16 = undefined;
    var suffixes: [4096]u8 = undefined;
    var stack: [4096]u8 = undefined;
    var bit_pos: usize = 0;
    var code_size: u4 = @intCast(minimum_code_size + 1);
    var next_code: u16 = end_code + 1;
    var old_code: ?u16 = null;
    var first_char: u8 = 0;
    var written: usize = 0;

    while (true) {
        const code = try readCode(data, &bit_pos, code_size);
        if (code == clear_code) {
            code_size = @intCast(minimum_code_size + 1);
            next_code = end_code + 1;
            old_code = null;
            continue;
        }
        if (code == end_code) {
            if (written != output.len) return error.InvalidGif;
            return;
        }
        if (code > next_code or code >= 4096) return error.InvalidGif;
        if (old_code == null) {
            if (code >= clear_code or written >= output.len) return error.InvalidGif;
            first_char = @intCast(code);
            output[written] = first_char;
            written += 1;
            old_code = code;
            continue;
        }

        const in_code = code;
        var current = code;
        var stack_len: usize = 0;
        if (code == next_code) {
            stack[stack_len] = first_char;
            stack_len += 1;
            current = old_code.?;
        }
        while (current >= clear_code) {
            if (current >= next_code or stack_len >= stack.len) return error.InvalidGif;
            stack[stack_len] = suffixes[current];
            stack_len += 1;
            current = prefixes[current];
        }
        first_char = @intCast(current);
        stack[stack_len] = first_char;
        stack_len += 1;
        while (stack_len > 0) {
            stack_len -= 1;
            if (written >= output.len) return error.InvalidGif;
            output[written] = stack[stack_len];
            written += 1;
        }

        if (next_code < 4096) {
            prefixes[next_code] = old_code.?;
            suffixes[next_code] = first_char;
            next_code += 1;
            if (next_code == (@as(u16, 1) << @intCast(code_size)) and code_size < 12)
                code_size += 1;
        }
        old_code = in_code;
    }
}

fn readCode(data: []const u8, bit_pos: *usize, code_size: u4) Error!u16 {
    const bits: usize = code_size;
    if (bit_pos.* > data.len * 8 or bits > data.len * 8 - bit_pos.*) return error.InvalidGif;
    var code: u16 = 0;
    for (0..bits) |i| {
        const at = bit_pos.* + i;
        code |= @as(u16, (data[at / 8] >> @intCast(at & 7)) & 1) << @intCast(i);
    }
    bit_pos.* += bits;
    return code;
}
