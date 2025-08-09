# Zig Solana Vanity Address Generator

## 1. Install Zig 0.11.0 or later

### Ubuntu/Debian

```bash
wget https://ziglang.org/download/0.11.0/zig-linux-x86_64-0.11.0.tar.xz
tar xf zig-linux-x86_64-0.11.0.tar.xz
export PATH=$PATH:$(pwd)/zig-linux-x86_64-0.11.0
sudo apt-get install -y libsqlite3-dev
```

### MacOS

```bash
brew install zig sqlite3
```

## 2. Compile the program

```bash
zig build-exe -O ReleaseFast vanity_generator.zig -lc -lsqlite3
```

## 3. Run the generator

```bash
./vanity_generator
```

The program will create a vanity_keys.db SQLite database file in the current directory.

## Notes

Default threads: 8


