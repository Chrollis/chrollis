const std = @import("std");

fn decimalToString(allocator: std.mem.Allocator, number: anytype) ![]const u8 {
    const info = @typeInfo(@TypeOf(number));
    if (info != .int or info.int.signedness != .unsigned) {
        @compileError("Only implemented for unsigned integers.");
    }

    const decimal = try std.fmt.allocPrint(allocator, "{d}", .{number});
    defer allocator.free(decimal);
    const digits = decimal.len;
    const commas = (digits - 1) / 3;
    const result = try allocator.alloc(u8, digits + commas);
    errdefer comptime unreachable;

    var result_index: usize = result.len - 1;
    var decimal_index: usize = decimal.len - 1;
    while (true) {
        if ((result.len - result_index) % 4 == 0) {
            result[result_index] = ',';
            result_index -= 1;
        }
        result[result_index] = decimal[decimal_index];
        if (result_index == 0 and decimal_index == 0) {
            break;
        } else if (result_index > 0 and decimal_index > 0) {} else unreachable;
        result_index -= 1;
        decimal_index -= 1;
    }
    return result;
}

pub fn render(
    allocator: std.mem.Allocator,
    template: []const u8,
    data: anytype,
) ![]const u8 {
    var output_writer = try std.Io.Writer.Allocating.initCapacity(
        allocator,
        template.len * 2,
    );
    errdefer output_writer.deinit();
    const writer = &(output_writer.writer);

    var i: usize = 0;
    while (i < template.len) {
        if (std.mem.indexOfPos(u8, template, i, "{{")) |start| {
            if (std.mem.indexOfPos(u8, template, start + 2, "}}")) |end| {
                try writer.writeAll(template[i..start]);
                defer i = end + 2;
                const name = std.mem.trim(u8, template[start + 2 .. end], " ");
                inline for (
                    @typeInfo(@TypeOf(data)).@"struct".fields,
                ) |candidate| {
                    if (std.mem.eql(u8, candidate.name, name)) {
                        const value = @field(data, candidate.name);
                        switch (@typeInfo(@TypeOf(value))) {
                            .int => {
                                const decimal = try decimalToString(
                                    allocator,
                                    value,
                                );
                                defer allocator.free(decimal);
                                try writer.writeAll(decimal);
                            },
                            .pointer => |pointer| {
                                if (pointer.size != .slice or
                                    pointer.child != u8)
                                {
                                    comptime unreachable;
                                }
                                try writer.writeAll(value);
                            },
                            .@"struct" => return error.InvalidField,
                            else => comptime unreachable,
                        }
                        break;
                    }
                } else {
                    return error.InvalidField;
                }
            } else {
                // If there is no closing }} treat the initial {{ as a literal
                try writer.writeAll(template[i..]);
                break;
            }
        } else {
            try writer.writeAll(template[i..]);
            break;
        }
    }

    return try output_writer.toOwnedSlice();
}

test "render replaces string and formatted integer fields" {
    const rendered = try render(
        std.testing.allocator,
        "{{ name }} has {{ stars }} stars and {{ repos }} repos.",
        .{
            .name = @as([]const u8, "Chrollis"),
            .stars = @as(u32, 1234),
            .repos = @as(u16, 7),
        },
    );
    defer std.testing.allocator.free(rendered);

    try std.testing.expectEqualStrings(
        "Chrollis has 1,234 stars and 7 repos.",
        rendered,
    );
}

test "render rejects unknown fields" {
    try std.testing.expectError(
        error.InvalidField,
        render(
            std.testing.allocator,
            "{{ missing }}",
            .{ .name = @as([]const u8, "Chrollis") },
        ),
    );
}
