#include "kira_restore.h"

#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <vector>

int main(int argc, char** argv) {
  if (argc != 6) {
    std::cerr << "Usage: kira_restore_cli <pack.akv> <width> <height> "
                 "<in.rgba> <out.rgba>\n";
    return 2;
  }
  const char* pack_path = argv[1];
  const int width = std::atoi(argv[2]);
  const int height = std::atoi(argv[3]);
  const char* in_path = argv[4];
  const char* out_path = argv[5];

  std::ifstream pf(pack_path, std::ios::binary);
  if (!pf) {
    std::cerr << "Failed to open pack: " << pack_path << "\n";
    return 1;
  }
  std::vector<uint8_t> pack((std::istreambuf_iterator<char>(pf)),
                            std::istreambuf_iterator<char>());

  std::ifstream inf(in_path, std::ios::binary);
  if (!inf) {
    std::cerr << "Failed to open input: " << in_path << "\n";
    return 1;
  }
  std::vector<uint8_t> src((std::istreambuf_iterator<char>(inf)),
                           std::istreambuf_iterator<char>());
  if (src.size() != static_cast<size_t>(width) * height * 4) {
    std::cerr << "Input byte size mismatch\n";
    return 1;
  }

  char err[512]{};
  KiraRestoreEngine* engine = kira_restore_create(1, err, sizeof(err));
  if (!engine) {
    std::cerr << "Engine init failed: " << err << "\n";
    return 1;
  }
  std::cout << "Vulkan device: " << kira_restore_device_name(engine) << "\n";

  if (kira_restore_load_model(engine, 0, pack.data(), pack.size(), err,
                              sizeof(err)) != 0) {
    std::cerr << "Model load failed: " << err << "\n";
    kira_restore_destroy(engine);
    return 1;
  }

  const int32_t scale = kira_restore_get_model_scale(engine, 0);
  if (scale <= 0) {
    std::cerr << "Invalid model scale: " << scale << "\n";
    kira_restore_destroy(engine);
    return 1;
  }
  std::cout << "Model scale: " << scale << "x (" << (width * scale) << "x"
            << (height * scale) << ")\n";

  std::vector<uint8_t> dst(
      static_cast<size_t>(width * scale) * (height * scale) * 4u, 0);
  for (int y = 0; y < height; y += KIRA_RESTORE_TILE_SIZE) {
    for (int x = 0; x < width; x += KIRA_RESTORE_TILE_SIZE) {
      if (kira_restore_run_tile(engine, 0, src.data(), width, height,
                                dst.data(), x, y, err, sizeof(err)) != 0) {
        std::cerr << "Tile (" << x << "," << y << ") failed: " << err << "\n";
        kira_restore_destroy(engine);
        return 1;
      }
    }
  }

  std::ofstream outf(out_path, std::ios::binary);
  outf.write(reinterpret_cast<const char*>(dst.data()),
             static_cast<std::streamsize>(dst.size()));
  kira_restore_destroy(engine);
  return outf.good() ? 0 : 1;
}
