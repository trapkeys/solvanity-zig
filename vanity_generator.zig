const std = @import("std");
const crypto = std.crypto;
const Thread = std.Thread;
const Mutex = Thread.Mutex;
const Atomic = std.atomic.Value;

const c = @cImport({
    @cInclude("sqlite3.h");
});

const BASE58_ALPHABET = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";
const TARGETS = [_][]const u8{ "pump", "bonk", "bags", "jups", "moon" };
const NUM_THREADS = 8;
const BATCH_SIZE = 1000;

var total_generated = Atomic(u64).init(0);
var found_count = Atomic(u64).init(0);
var db_mutex = Mutex{};
var db: ?*c.sqlite3 = null;
var start_time: i64 = 0;

fn base58Encode(allocator: std.mem.Allocator, input: []const u8) ![]u8 {
    const size = (input.len * 138) / 100 + 1;
    const buffer = try allocator.alloc(u8, size);
    defer allocator.free(buffer);
    @memset(buffer, 0);

    var zeros: usize = 0;
    for (input) |byte| {
        if (byte != 0) break;
        zeros += 1;
    }

    for (input[zeros..]) |byte| {
        var carry: u32 = byte;
        for (buffer) |*b| {
            carry += @as(u32, b.*) << 8;
            b.* = @intCast(carry % 58);
            carry /= 58;
        }
    }

    var output = std.ArrayList(u8).init(allocator);

    var i: usize = 0;
    while (i < zeros) : (i += 1) {
        try output.append('1');
    }

    i = size;
    while (i > 0) {
        i -= 1;
        if (buffer[i] != 0 or i == 0) {
            try output.append(BASE58_ALPHABET[buffer[i]]);
            if (i == 0) break;
        }
    }

    return output.toOwnedSlice();
}

fn checkSuffix(address: []const u8) ?[]const u8 {
    if (address.len < 4) return null;

    const suffix = address[address.len - 4 ..];
    for (TARGETS) |target| {
        if (std.mem.eql(u8, suffix, target)) {
            return target;
        }
    }
    return null;
}

fn saveToDb(suffix: []const u8, public_key: []const u8, private_key: []const u8) void {
    db_mutex.lock();
    defer db_mutex.unlock();

    var sql_buf: [512]u8 = undefined;
    const timestamp = std.time.timestamp();

    const sql = std.fmt.bufPrint(&sql_buf, "INSERT INTO keypairs (suffix, public_key, private_key, timestamp) VALUES ('{s}', '{s}', '{s}', {})", .{ suffix, public_key, private_key, timestamp }) catch return;

    _ = c.sqlite3_exec(db, sql.ptr, null, null, null);
}

fn workerThread(thread_id: usize) void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    while (true) {
        var i: usize = 0;
        while (i < BATCH_SIZE) : (i += 1) {
            var seed: [crypto.sign.Ed25519.SecretKey.encoded_length]u8 = undefined;
            crypto.random.bytes(&seed);

            const secret_key = crypto.sign.Ed25519.SecretKey.fromBytes(seed) catch continue;

            const keypair = crypto.sign.Ed25519.KeyPair.fromSecretKey(secret_key) catch continue;

            const public_base58 = base58Encode(allocator, &keypair.public_key.bytes) catch continue;
            defer allocator.free(public_base58);

            if (checkSuffix(public_base58)) |suffix| {
                var full_private: [64]u8 = undefined;
                @memcpy(full_private[0..64], &seed);
                @memcpy(full_private[32..64], &keypair.public_key.bytes);

                const private_base58 = base58Encode(allocator, &full_private) catch continue;
                defer allocator.free(private_base58);

                std.debug.print("[Thread {}] Found match! Suffix: {s}, Public: {s}\n", .{ thread_id, suffix, public_base58 });

                saveToDb(suffix, public_base58, private_base58);
                _ = found_count.fetchAdd(1, .monotonic);
            }

            const total = total_generated.fetchAdd(1, .monotonic) + 1;

            if (total % 1000000 == 0) {
                const now = std.time.timestamp();
                const elapsed = @as(f64, @floatFromInt(now - start_time));
                const rate = @as(f64, @floatFromInt(total)) / elapsed;
                const found = found_count.load(.monotonic);

                std.debug.print("Generated: {} | Found: {} | Rate: {d:.0} keys/sec\n", .{ total, found, rate });

                if (total % 100000000 == 0) {
                    std.debug.print("100M milestone: {d:.2} seconds\n", .{elapsed});
                }
            }
        }
    }
}

pub fn main() !void {
    // Initialize SQLite
    if (c.sqlite3_open("vanity_keys.db", &db) != c.SQLITE_OK) {
        std.debug.print("Failed to open database\n", .{});
        return;
    }
    defer _ = c.sqlite3_close(db);

    const create_table =
        \\CREATE TABLE IF NOT EXISTS keypairs (
        \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
        \\  suffix TEXT NOT NULL,
        \\  public_key TEXT NOT NULL,
        \\  private_key TEXT NOT NULL,
        \\  timestamp INTEGER NOT NULL
        \\);
    ;

    _ = c.sqlite3_exec(db, create_table, null, null, null);

    std.debug.print("Starting Solana vanity address generator with {} threads...\n", .{NUM_THREADS});
    start_time = std.time.timestamp();

    var threads: [NUM_THREADS]Thread = undefined;
    for (&threads, 0..) |*thread, i| {
        thread.* = try Thread.spawn(.{}, workerThread, .{i});
    }

    for (threads) |thread| {
        thread.join();
    }
}
