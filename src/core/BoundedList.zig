// Version-proof, fixed-capacity list used everywhere in place of dynamic
// arrays. Never allocates; returns `error.CapacityExceeded` on overflow.

pub fn BoundedList(comptime Item: type, comptime capacity_max: u32) type {
    return struct {
        items_buffer: [capacity_max]Item = undefined,
        count: u32 = 0,

        pub const Self = @This();
        pub const Error = error{CapacityExceeded};

        pub fn initEmpty(target: *Self) void {
            target.* = .{};
        }

        pub fn slice(self: *Self) []Item {
            return self.items_buffer[0..self.count];
        }

        pub fn constSlice(self: *const Self) []const Item {
            return self.items_buffer[0..self.count];
        }

        pub fn append(self: *Self, item: Item) Error!void {
            if (self.count >= capacity_max) {
                return error.CapacityExceeded;
            }
            self.items_buffer[self.count] = item;
            self.count += 1;
        }

        pub fn appendAssumeCapacity(self: *Self, item: Item) void {
            self.items_buffer[self.count] = item;
            self.count += 1;
        }

        pub fn pop(self: *Self) ?Item {
            if (self.count == 0) {
                return null;
            }
            self.count -= 1;
            return self.items_buffer[self.count];
        }

        pub fn clear(self: *Self) void {
            self.count = 0;
        }

        pub fn isFull(self: *const Self) bool {
            return self.count >= capacity_max;
        }
    };
}
