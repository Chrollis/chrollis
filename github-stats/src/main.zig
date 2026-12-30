const builtin = @import("builtin");
const std = @import("std");
const version = @import("options").version;

const argparse = @import("argparse.zig");
const glob = @import("glob.zig");
const renderTemplate = @import("template.zig").render;

const HttpClient = @import("http_client.zig");
const Statistics = @import("statistics.zig");

pub const std_options: std.Options = .{
    .logFn = logFn,
    // Even though we change it later, this is necessary to ensure that debug
    // logs aren't stripped in release builds.
    .log_level = .debug,
};

var log_level: std.log.Level = switch (builtin.mode) {
    .Debug => .debug,
    else => .warn,
};

fn logFn(
    comptime message_level: std.log.Level,
    comptime scope: @TypeOf(.enum_literal),
    comptime format: []const u8,
    args: anytype,
) void {
    if (@intFromEnum(message_level) <= @intFromEnum(log_level)) {
        std.log.defaultLog(message_level, scope, format, args);
    }
}

const embedded_overview_template = @embedFile("templates/overview.svg");
const embedded_languages_template = @embedFile("templates/languages.svg");

const Args = struct {
    access_token: ?[]const u8 = null,
    json_input_file: ?[]const u8 = null,
    json_output_file: ?[]const u8 = null,
    utc_offset_hours: i64 = 8,
    silent: bool = false,
    debug: bool = false,
    verbose: bool = false,
    exclude_repos: ?[]const u8 = null,
    exclude_langs: ?[]const u8 = null,
    exclude_private: bool = false,
    overview_output_file: ?[]const u8 = null,
    languages_output_file: ?[]const u8 = null,
    overview_template: ?[]const u8 = null,
    languages_template: ?[]const u8 = null,
    max_retries: ?usize = 25,
    version: bool = false,
    dump_overview_template: ?[]const u8 = null,
    dump_languages_template: ?[]const u8 = null,

    const Self = @This();

    pub fn init(main_init: std.process.Init) !Self {
        return try argparse.parse(main_init, Self, struct {
            fn validate(a: Self, stderr: *std.Io.Writer) !bool {
                if ((a.access_token == null or a.access_token.?.len == 0) and
                    a.json_input_file == null and !a.version)
                {
                    try stderr.print(
                        "You must pass an input file or a GitHub token.\n",
                        .{},
                    );
                    return false;
                }
                return true;
            }
        }.validate);
    }

    pub fn deinit(self: Self, allocator: std.mem.Allocator) void {
        inline for (@typeInfo(Self).@"struct".fields) |field| {
            switch (@typeInfo(field.type)) {
                .optional => |optional| {
                    switch (@typeInfo(optional.child)) {
                        .pointer => |pointer| switch (pointer.size) {
                            .slice => if (@field(self, field.name)) |p|
                                allocator.free(p),
                            else => comptime unreachable,
                        },
                        .bool, .int => {},
                        else => comptime unreachable,
                    }
                },
                .pointer => |p| switch (p.size) {
                    .slice => allocator.free(@field(self, field.name)),
                    else => comptime unreachable,
                },
                .bool, .int => {},
                else => comptime unreachable,
            }
        }
    }
};

fn renderOverview(
    arena: *std.heap.ArenaAllocator,
    stats: anytype,
    template: []const u8,
) ![]const u8 {
    const a = arena.allocator();
    return renderTemplate(a, template, stats);
}

fn renderLanguages(
    arena: *std.heap.ArenaAllocator,
    stats: anytype,
    template: []const u8,
) ![]const u8 {
    const a = arena.allocator();
    const progress = try a.alloc([]const u8, stats.languages.count());
    const lang_list = try a.alloc([]const u8, stats.languages.count());
    for (
        stats.languages.keys(),
        stats.languages.values(),
        progress,
        lang_list,
        0..,
    ) |language, count, *progress_s, *lang_s, i| {
        const color = stats.language_colors.get(language);
        const percent =
            100 * if (stats.languages_total == 0)
                0.0
            else
                @as(f64, @floatFromInt(count)) /
                    @as(f64, @floatFromInt(stats.languages_total));
        progress_s.* = try std.fmt.allocPrint(a,
            \\<span style="
            \\  background-color: {s}; 
            \\  width: {d:.3}%;
            \\" class="progress-item"></span>
        , .{ color orelse "#000", percent });
        lang_s.* = try std.fmt.allocPrint(a,
            \\<li style="animation-delay: {d}ms;">
            \\  <svg 
            \\      xmlns="http://www.w3.org/2000/svg" 
            \\      class="octicon"
            \\      style="fill: {s};" 
            \\      viewBox="0 0 16 16" 
            \\      version="1.1" 
            \\      width="16" 
            \\      height="16"
            \\  ><path 
            \\      fill-rule="evenodd" 
            \\      d="M8 4a4 4 0 100 8 4 4 0 000-8z"
            \\  ></path></svg>
            \\  <span class="lang">{s}</span>
            \\  <span class="percent">{d:.2}%</span>
            \\</li>
            \\
        , .{ (i + 1) * 150, color orelse "#000", language, percent });
    }
    return renderTemplate(
        a,
        template,
        struct {
            lang_list: []const u8,
            progress: []const u8,
            updated_at: []const u8,
            token_status: []const u8,
            token_status_class: []const u8,
        }{
            .lang_list = try std.mem.concat(a, u8, lang_list),
            .progress = try std.mem.concat(a, u8, progress),
            .updated_at = stats.updated_at,
            .token_status = stats.token_status,
            .token_status_class = stats.token_status_class,
        },
    );
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    const args = try Args.init(init);
    defer args.deinit(allocator);
    if (args.silent) {
        log_level = .err;
    } else if (args.debug) {
        log_level = .debug;
    } else if (args.verbose) {
        log_level = .info;
    }

    if (args.version) {
        const stdout = std.Io.File.stdout();
        var writer = stdout.writer(io, &.{});
        try writer.interface.print(
            \\GitHub Stats version {s}
            \\https://github.com/jstrieb/github-stats
            \\Created by Jacob Strieb
            \\
        , .{version});
        return;
    }

    if (args.dump_overview_template) |path| {
        try writeFile(io, path, embedded_overview_template);
        return;
    }

    if (args.dump_languages_template) |path| {
        try writeFile(io, path, embedded_languages_template);
        return;
    }

    const exclude_repos =
        if (args.exclude_repos) |exclude|
            try splitList(allocator, exclude, " ,\t\r\n|\"'\x00")
        else
            null;
    defer if (exclude_repos) |exclude| allocator.free(exclude);
    const exclude_langs =
        if (args.exclude_langs) |exclude|
            try splitList(allocator, exclude, ",\t\r\n|\"'\x00")
        else
            null;
    defer if (exclude_langs) |exclude| allocator.free(exclude);

    var stats: Statistics = if (args.json_input_file) |path| stats: {
        const data = try readFile(allocator, io, path);
        defer allocator.free(data);
        break :stats try Statistics.initFromJson(allocator, data);
    } else if (args.access_token) |access_token| stats: {
        var client: HttpClient = try .init(allocator, io, access_token);
        defer client.deinit();

        const status = try probeAccessToken(&client);
        if (status == .unauthorized) {
            std.log.err("GitHub rejected the access token.", .{});
            try markCardAsStale(
                allocator,
                io,
                args.languages_output_file orelse "languages.svg",
            );
            std.log.err("Kept the previous languages card and marked it as rejected.", .{});
            return;
        }
        if (status != .ok) {
            // Something else went wrong (rate limit, network, ...). Let the
            // statistics collection below report the real problem.
            std.log.warn(
                "Token check returned HTTP {d}; continuing anyway.",
                .{@intFromEnum(status)},
            );
        }

        std.log.info("Collecting statistics from GitHub API", .{});
        break :stats try Statistics.init(
            &client,
            allocator,
            io,
            args.max_retries,
        );
    } else unreachable;
    defer stats.deinit(allocator);

    if (args.json_output_file) |path| {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        try writeFile(
            io,
            path,
            try std.json.Stringify.valueAlloc(
                arena.allocator(),
                stats,
                .{ .whitespace = .indent_2 },
            ),
        );
    }

    const updated_at = try formatTimestamp(allocator, io, args.utc_offset_hours);
    defer allocator.free(updated_at);
    const token_status: []const u8 = if (args.json_input_file != null)
        "unchecked"
    else
        "valid";
    const token_status_class: []const u8 = if (args.json_input_file != null)
        "muted"
    else
        "ok";
    const repo_scope: []const u8 = if (args.exclude_private)
        "public repos"
    else
        "public + private repos";

    var aggregate_stats: struct {
        languages: std.array_hash_map.String(u64),
        language_colors: std.array_hash_map.String([]const u8),
        contributions: usize,
        name: []const u8,
        updated_at: []const u8,
        token_status: []const u8,
        token_status_class: []const u8,
        repo_scope: []const u8,
        version: []const u8,
        languages_total: usize = 0,
        stars: usize = 0,
        forks: usize = 0,
        lines_changed: usize = 0,
        views: usize = 0,
        repos: usize = 0,
    } = .{
        .contributions = stats.repo_contributions +
            stats.issue_contributions +
            stats.commit_contributions +
            stats.pr_contributions +
            stats.review_contributions,
        .languages = try .init(allocator, &.{}, &.{}),
        .language_colors = try .init(allocator, &.{}, &.{}),
        .name = stats.name,
        .updated_at = updated_at,
        .token_status = token_status,
        .token_status_class = token_status_class,
        .repo_scope = repo_scope,
        .version = version,
    };
    defer aggregate_stats.languages.deinit(allocator);
    defer aggregate_stats.language_colors.deinit(allocator);
    for (stats.repositories) |repository| {
        if (glob.matchAny(exclude_repos orelse &.{}, repository.name) or
            (args.exclude_private and repository.private))
        {
            continue;
        }
        aggregate_stats.stars += repository.stars;
        aggregate_stats.forks += repository.forks;
        aggregate_stats.lines_changed += repository.lines_changed;
        aggregate_stats.views += repository.views;
        aggregate_stats.repos += 1;
        if (repository.languages) |langs| for (langs) |language| {
            if (glob.matchAny(exclude_langs orelse &.{}, language.name)) {
                continue;
            }
            if (language.color) |color| {
                try aggregate_stats.language_colors.put(
                    allocator,
                    language.name,
                    color,
                );
            }
            var total = aggregate_stats.languages.get(language.name) orelse 0;
            total += language.size;
            try aggregate_stats.languages.put(allocator, language.name, total);
            aggregate_stats.languages_total += language.size;
        };
    }
    aggregate_stats.languages.sort(struct {
        values: @TypeOf(aggregate_stats.languages.values()),
        pub fn lessThan(self: @This(), a: usize, b: usize) bool {
            // Sort in reverse order
            return self.values[a] > self.values[b];
        }
    }{ .values = aggregate_stats.languages.values() });

    {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();

        try writeFile(
            io,
            args.overview_output_file orelse "overview.svg",
            try renderOverview(
                &arena,
                aggregate_stats,
                if (args.overview_template) |template|
                    try readFile(arena.allocator(), io, template)
                else
                    embedded_overview_template,
            ),
        );

        try writeFile(
            io,
            args.languages_output_file orelse "languages.svg",
            try renderLanguages(
                &arena,
                aggregate_stats,
                if (args.languages_template) |template|
                    try readFile(arena.allocator(), io, template)
                else
                    embedded_languages_template,
            ),
        );
    }
}

test {
    std.testing.refAllDecls(@This());
}

test "formatTimestampAt formats UTC offsets and calendar rollovers" {
    const utc = try formatTimestampAt(std.testing.allocator, 0, 0);
    defer std.testing.allocator.free(utc);
    try std.testing.expectEqualStrings("1970-01-01 00:00 UTC", utc);

    const positive = try formatTimestampAt(std.testing.allocator, 1798645500, 8);
    defer std.testing.allocator.free(positive);
    try std.testing.expectEqualStrings(
        "2026-12-30 23:45 UTC+8",
        positive,
    );

    const negative = try formatTimestampAt(std.testing.allocator, 0, -5);
    defer std.testing.allocator.free(negative);
    try std.testing.expectEqualStrings(
        "1969-12-31 19:00 UTC-5",
        negative,
    );

    const leap_day = try formatTimestampAt(std.testing.allocator, 1709249400, 1);
    defer std.testing.allocator.free(leap_day);
    try std.testing.expectEqualStrings(
        "2024-03-01 00:30 UTC+1",
        leap_day,
    );
}

test "markTokenRejected updates valid and unchecked cards idempotently" {
    const card = "<svg><text class=\"footer ok\" x=\"339\" y=\"216\" " ++
        "text-anchor=\"end\">ACCESS_TOKEN valid</text></svg>";
    const expected = "<svg><text class=\"footer bad\" x=\"339\" y=\"216\" " ++
        "text-anchor=\"end\">ACCESS_TOKEN rejected</text></svg>";

    const rejected = try markTokenRejected(std.testing.allocator, card);
    defer std.testing.allocator.free(rejected);
    try std.testing.expectEqualStrings(expected, rejected);

    const rejected_again = try markTokenRejected(
        std.testing.allocator,
        rejected,
    );
    defer std.testing.allocator.free(rejected_again);
    try std.testing.expectEqualStrings(expected, rejected_again);

    const unchecked =
        "<svg><text class=\"footer muted\">ACCESS_TOKEN unchecked</text></svg>";
    const expected_from_unchecked =
        "<svg><text class=\"footer bad\">ACCESS_TOKEN rejected</text></svg>";
    const rejected_unchecked = try markTokenRejected(
        std.testing.allocator,
        unchecked,
    );
    defer std.testing.allocator.free(rejected_unchecked);
    try std.testing.expectEqualStrings(
        expected_from_unchecked,
        rejected_unchecked,
    );
}

test "markTokenRejected rejects cards without token footer" {
    try std.testing.expectError(
        error.MissingFooter,
        markTokenRejected(std.testing.allocator, "<svg></svg>"),
    );
}

test "overview template includes repository scope and version" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const rendered = try renderOverview(
        &arena,
        .{
            .name = @as([]const u8, "Chrollis"),
            .stars = @as(usize, 7),
            .forks = @as(usize, 3),
            .contributions = @as(usize, 42),
            .lines_changed = @as(usize, 1234),
            .views = @as(usize, 9),
            .repos = @as(usize, 5),
            .repo_scope = @as([]const u8, "public + private repos"),
            .version = @as([]const u8, "2.0.1-test"),
        },
        embedded_overview_template,
    );

    try std.testing.expect(
        std.mem.indexOf(
            u8,
            rendered,
            "<text class=\"footer\" x=\"21\" y=\"216\">" ++
                "public + private repos</text>",
        ) != null,
    );
    try std.testing.expect(
        std.mem.indexOf(
            u8,
            rendered,
            "github-stats v2.0.1-test</text>",
        ) != null,
    );
}

test "languages template includes update time and token footer" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const rendered = try renderTemplate(
        arena.allocator(),
        embedded_languages_template,
        .{
            .lang_list = @as([]const u8, ""),
            .progress = @as([]const u8, ""),
            .updated_at = @as([]const u8, "2026-12-30 23:45 UTC+8"),
            .token_status = @as([]const u8, "rejected"),
            .token_status_class = @as([]const u8, "bad"),
        },
    );

    try std.testing.expect(
        std.mem.indexOf(
            u8,
            rendered,
            "<text class=\"footer\" x=\"21\" y=\"216\">" ++
                "Updated 2026-12-30 23:45 UTC+8</text>",
        ) != null,
    );
    try std.testing.expect(
        std.mem.indexOf(
            u8,
            rendered,
            "<text class=\"footer bad\" x=\"339\" y=\"216\" " ++
                "text-anchor=\"end\">ACCESS_TOKEN rejected</text>",
        ) != null,
    );
}

/// GitHub does not expose an expiry date for access tokens, so the only way to
/// know whether a token still works is to use it once.
fn probeAccessToken(client: *HttpClient) !std.http.Status {
    const response = try client.rest("https://api.github.com/user");
    defer client.allocator.free(response.body);
    return response.status;
}

/// Keeps the last generated languages card when GitHub rejects the token and
/// rewrites its footer so stale statistics are not shown as fresh.
fn markCardAsStale(
    allocator: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
) !void {
    const card = readFile(allocator, io, path) catch |err| switch (err) {
        error.FileNotFound => {
            std.log.err(
                "No previous card at '{s}' to keep. At least one successful " ++
                    "run is needed before the token can be rejected.",
                .{path},
            );
            return err;
        },
        else => return err,
    };
    defer allocator.free(card);
    const marked = markTokenRejected(allocator, card) catch |err| switch (err) {
        error.MissingFooter => {
            std.log.err(
                "The previous card has no footer to update. It was generated " ++
                    "by an older version, so there is nothing to mark as stale.",
                .{},
            );
            return err;
        },
        else => return err,
    };
    defer allocator.free(marked);
    try writeFile(io, path, marked);
}

fn markTokenRejected(
    allocator: std.mem.Allocator,
    card: []const u8,
) ![]const u8 {
    const marker = ">ACCESS_TOKEN ";
    const start = std.mem.indexOf(u8, card, marker) orelse
        return error.MissingFooter;
    const text_start = start + 1;
    const relative_end = std.mem.indexOf(u8, card[text_start..], "</text>") orelse
        return error.MissingFooter;
    const text_end = text_start + relative_end;
    const with_text = try std.mem.concat(allocator, u8, &.{
        card[0..text_start],
        "ACCESS_TOKEN rejected",
        card[text_end..],
    });
    defer allocator.free(with_text);

    // Restyle the footer, whatever its previous state ("ok" from a regular
    // run, "muted" from a `--json-input-file` card), while staying idempotent
    // on cards that are already marked as rejected.
    const class_prefix = "class=\"footer ";
    const class_pos = std.mem.indexOf(u8, with_text, class_prefix) orelse
        return try allocator.dupe(u8, with_text);
    const value_start = class_pos + "class=\"".len;
    const value_end = std.mem.indexOfPos(u8, with_text, value_start, "\"") orelse
        return error.MissingFooter;
    if (std.mem.eql(u8, with_text[value_start..value_end], "footer bad")) {
        return try allocator.dupe(u8, with_text);
    }

    return try std.mem.concat(allocator, u8, &.{
        with_text[0..value_start],
        "footer bad",
        with_text[value_end..],
    });
}

/// Formats "now" in the given UTC offset without relying on the C timezone
/// database, so the output does not depend on the machine running the job.
fn formatTimestamp(
    allocator: std.mem.Allocator,
    io: std.Io,
    offset_hours: i64,
) ![]const u8 {
    const now = std.Io.Clock.real.now(io).toSeconds();
    return formatTimestampAt(allocator, now, offset_hours);
}

fn formatTimestampAt(
    allocator: std.mem.Allocator,
    unix_seconds: i64,
    offset_hours: i64,
) ![]const u8 {
    const seconds = unix_seconds + offset_hours * 3600;
    const days = @divFloor(seconds, 86400);
    const second_of_day = seconds - days * 86400;
    const hour = @divFloor(second_of_day, 3600);
    const minute = @divFloor(second_of_day - hour * 3600, 60);

    // Convert days since the Unix epoch to a civil date (Howard Hinnant's
    // "civil_from_days" algorithm).
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const day_of_era = z - era * 146097;
    const year_of_era = @divFloor(
        day_of_era - @divFloor(day_of_era, 1460) +
            @divFloor(day_of_era, 36524) - @divFloor(day_of_era, 146096),
        365,
    );
    const day_of_year = day_of_era - (365 * year_of_era +
        @divFloor(year_of_era, 4) - @divFloor(year_of_era, 100));
    const month_index = @divFloor(5 * day_of_year + 2, 153);
    const day = day_of_year - @divFloor(153 * month_index + 2, 5) + 1;
    const month = if (month_index < 10) month_index + 3 else month_index - 9;
    const year_estimate = year_of_era + era * 400;
    const year = if (month <= 2) year_estimate + 1 else year_estimate;

    const zone = if (offset_hours > 0)
        try std.fmt.allocPrint(allocator, "UTC+{d}", .{offset_hours})
    else if (offset_hours < 0)
        try std.fmt.allocPrint(allocator, "UTC-{d}", .{-offset_hours})
    else
        try allocator.dupe(u8, "UTC");
    defer allocator.free(zone);

    // Zig prints a leading `+` when a width spec is used on a signed integer,
    // so format the (non-negative) date components as unsigned.
    return try std.fmt.allocPrint(
        allocator,
        "{d}-{d:02}-{d:02} {d:02}:{d:02} {s}",
        .{
            @as(u32, @intCast(year)),
            @as(u32, @intCast(month)),
            @as(u32, @intCast(day)),
            @as(u32, @intCast(hour)),
            @as(u32, @intCast(minute)),
            zone,
        },
    );
}

fn readFile(
    allocator: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
) ![]const u8 {
    std.log.info("Reading data from '{s}'", .{path});
    const in =
        if (std.mem.eql(u8, path, "-"))
            std.Io.File.stdin()
        else
            try std.Io.Dir.cwd().openFile(io, path, .{});
    defer if (!std.mem.eql(u8, path, "-")) in.close(io);
    var read_buffer: [64 * 1024]u8 = undefined;
    var reader = in.reader(io, &read_buffer);
    return try (&reader.interface).allocRemaining(allocator, .unlimited);
}

fn writeFile(
    io: std.Io,
    path: []const u8,
    data: []const u8,
) !void {
    std.log.info("Writing data to '{s}'", .{path});
    const out =
        if (std.mem.eql(u8, path, "-"))
            std.Io.File.stdout()
        else
            try std.Io.Dir.cwd().createFile(io, path, .{});
    defer if (!std.mem.eql(u8, path, "-")) out.close(io);
    var write_buffer: [64 * 1024]u8 = undefined;
    var writer = out.writer(io, &write_buffer);
    try writer.interface.writeAll(data);
    try writer.interface.flush();
}

fn splitList(
    allocator: std.mem.Allocator,
    original: []const u8,
    separators: []const u8,
) ![][]const u8 {
    var list = try std.ArrayList([]const u8).initCapacity(allocator, 16);
    errdefer list.deinit(allocator);
    var iterator = std.mem.tokenizeAny(u8, original, separators);
    while (iterator.next()) |pattern| {
        try list.append(allocator, std.mem.trim(u8, pattern, " "));
    }
    return try list.toOwnedSlice(allocator);
}
