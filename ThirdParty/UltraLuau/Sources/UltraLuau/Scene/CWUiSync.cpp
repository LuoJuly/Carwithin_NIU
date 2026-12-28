// Multi-display native script UI session backed by the verified in-memory
// CarDDP asset store. This implementation is transport-agnostic: callers on
// one owning thread deliver incoming inner binary plists, tick the script
// clocks, and take outgoing inner plists for their own Ultra envelope.
#include <UltraLuau.h>
#include <headunit/theme/script_runtime.hpp>
#include <cmath>
#include <map>
#include <memory>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace host = headunit::theme::script;

namespace {
constexpr std::size_t max_asset_bytes = 4 * 1024 * 1024;
constexpr std::size_t max_asset_total = 48 * 1024 * 1024;
constexpr std::size_t max_assets = 4096;
constexpr std::size_t max_displays = 2;
constexpr std::size_t max_message = 512 * 1024;
constexpr double display_width = 1920;
constexpr double display_height = 720;
constexpr double display_frame_duration = 1.0 / 30.0;

bool valid_identifier(const char *value) {
  if (!value || !*value) return false;
  std::size_t length = 0;
  while (value[length]) {
    if (++length > 128) return false;
    const unsigned char c = static_cast<unsigned char>(value[length - 1]);
    if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
          c == '.' || c == '_' || c == '-'))
      return false;
  }
  return true;
}

bool valid_asset_path(std::string_view path) {
  if (path.empty() || path.size() > 1024 || path.front() == '/' || path.find('\0') != path.npos ||
      path.find('\\') != path.npos || path.find("..") != path.npos)
    return false;
  const bool supported = path.ends_with(".lua") || path.ends_with(".png") ||
                         path.ends_with(".plist");
  return supported;
}
}  // namespace

struct CWUiSession {
  struct Display {
    std::string id;
    std::unique_ptr<host::Runtime> vm;
    std::string error;
    bool faulted = false;
    bool connected = false;
    std::uint64_t generation = 0;
  };
  std::map<std::string, std::string, std::less<>> assets;
  std::size_t bytes = 0;
  std::vector<Display> displays;
  std::size_t next = 0;
  std::string last_display;
  std::vector<std::uint8_t> last_outgoing;
  bool has_last_tick = false;
  double last_tick = 0;

  Display *find(std::string_view id) {
    for (auto &display : displays)
      if (display.id == id) return &display;
    return nullptr;
  }
  const Display *find(std::string_view id) const {
    for (const auto &display : displays)
      if (display.id == id) return &display;
    return nullptr;
  }
  std::string read(std::string_view name) const {
    auto found = assets.find(name);
    if (found == assets.end()) throw std::runtime_error("missing resource: " + std::string(name));
    if (found->second.size() > max_asset_bytes) throw std::runtime_error("resource exceeds limit");
    return found->second;
  }
  void retire(Display &display, std::string reason) {
    ++display.generation;
    if (display.vm) {
      try {
        display.vm->set_connected(false);
      } catch (...) {
      }
      display.vm.reset();
    }
    display.connected = false;
    display.faulted = true;
    if (!reason.empty()) display.error = std::move(reason);
  }
};

CWUiSession *cw_ui_create() {
  try {
    return new CWUiSession;
  } catch (...) {
    return nullptr;
  }
}

void cw_ui_free(CWUiSession *session) { delete session; }

int cw_ui_add_asset(CWUiSession *session, const char *name, const uint8_t *bytes,
                    size_t length) {
  if (!session || !name || !bytes || !length || length > max_asset_bytes ||
      session->assets.size() >= max_assets || session->bytes > max_asset_total - length)
    return -1;
  try {
    std::string path(name);
    if (!valid_asset_path(path) || session->assets.find(path) != session->assets.end())
      return 0;
    session->assets.emplace(std::move(path), std::string(reinterpret_cast<const char *>(bytes), length));
    session->bytes += length;
    return 1;
  } catch (...) {
    return 0;
  }
}

int cw_ui_start_display(CWUiSession *session, const char *display, const char *layout,
                        const char *palette, int dark, int speed_max_kmh, int speed_max_mph) {
  if (!session || !valid_identifier(display) || session->displays.size() >= max_displays ||
      session->find(display) != nullptr)
    return -1;
  if (!layout || !palette || speed_max_kmh < 1 || speed_max_kmh > 300 || speed_max_mph < 1 ||
      speed_max_mph > 186)
    return -1;
  try {
    session->displays.push_back(CWUiSession::Display{});
    auto &entry = session->displays.back();
    entry.id = display;
    try {
      session->read("main.lua");
      host::Limits limits;
      limits.startup_ms = 5000;
      limits.frame_ms = 50;
      entry.vm = std::make_unique<host::Runtime>(
          [session](std::string_view path) { return session->read(path); },
          host::Display{entry.id, static_cast<std::uint32_t>(display_width),
                        static_cast<std::uint32_t>(display_height), display_frame_duration,
                        speed_max_kmh, speed_max_mph},
          limits);
      auto &vm = *entry.vm;
      vm.select_startup_layout(layout);
      vm.select_remote_map_component();
      vm.set_appearance(palette, dark != 0);
      vm.bind_verification_reporter([](const host::VerificationReport &) {});
      headunit::theme::video::Input video;
      video.identifier = "iPhoneVideo";
      video.width = static_cast<unsigned>(display_width);
      video.height = static_cast<unsigned>(display_height);
      video.frame_duration = display_frame_duration;
      video.type = 3;  // iPhoneVideo
      vm.add_video_input(std::move(video));
      vm.set_connected(true);
      vm.set_foregrounded(true);
      vm.evaluate(session->read("main.lua"), "@main.lua");
      vm.start_tasks(0);
      entry.connected = true;
      entry.generation = vm.message_generation();
      return 1;
    } catch (const std::exception &error) {
      std::string detail = error.what();
      entry.error = detail.substr(0, 512);
      entry.faulted = true;
      entry.vm.reset();
      return 0;
    } catch (...) {
      entry.error = "script startup failed";
      entry.faulted = true;
      entry.vm.reset();
      return 0;
    }
  } catch (...) {
    return 0;
  }
}

int cw_ui_set_connected(CWUiSession *session, int connected) {
  if (!session) return -1;
  int result = 1;
  for (auto &display : session->displays) {
    if (!display.vm || display.faulted) continue;
    try {
      display.vm->set_connected(connected != 0);
      display.connected = connected != 0;
      display.generation = display.vm->message_generation();
    } catch (const std::exception &error) {
      session->retire(display, error.what());
      result = 0;
    } catch (...) {
      session->retire(display, "disconnect failed");
      result = 0;
    }
  }
  if (!connected) session->next = 0;
  return result;
}

int cw_ui_set_display_connected(CWUiSession *session, const char *display, int connected) {
  if (!session || !display) return -1;
  auto *entry = session->find(display);
  if (!entry || !entry->vm || entry->faulted) return 0;
  try {
    entry->vm->set_connected(connected != 0);
    entry->connected = connected != 0;
    entry->generation = entry->vm->message_generation();
    return 1;
  } catch (const std::exception &error) {
    session->retire(*entry, error.what());
    return 0;
  } catch (...) {
    session->retire(*entry, "display disconnect failed");
    return 0;
  }
}

int cw_ui_receive(CWUiSession *session, const char *display, const uint8_t *bytes,
                  size_t length) {
  if (!session || !display || !bytes || !length || length > max_message) return 0;
  auto *entry = session->find(display);
  if (!entry || !entry->vm || entry->faulted || !entry->connected) return 0;
  try {
    headunit::Bytes payload(bytes, bytes + length);
    return entry->vm->receive(std::move(payload)) ? 1 : 0;
  } catch (const std::exception &error) {
    session->retire(*entry, error.what());
    return 0;
  } catch (...) {
    session->retire(*entry, "receive failed");
    return 0;
  }
}

int cw_ui_tick(CWUiSession *session, double seconds) {
  if (!session || !std::isfinite(seconds) || seconds < 0) return -1;
  if (session->has_last_tick && seconds < session->last_tick) return -1;
  session->has_last_tick = true;
  session->last_tick = seconds;
  int healthy = 0;
  for (auto &display : session->displays) {
    if (!display.vm || display.faulted) continue;
    try {
      display.vm->tick(seconds);
      ++healthy;
    } catch (const std::exception &error) {
      session->retire(display, error.what());
    } catch (...) {
      session->retire(display, "script tick failed");
    }
  }
  return healthy;
}

int cw_ui_take_outgoing(CWUiSession *session, const char **display, const uint8_t **bytes,
                        size_t *length, uint64_t *generation) {
  if (!session || !display || !bytes || !length || !generation) return -1;
  const auto count = session->displays.size();
  for (std::size_t offset = 0; offset < count; ++offset) {
    const auto index = (session->next + offset) % count;
    auto &entry = session->displays[index];
    if (!entry.vm || entry.faulted || !entry.connected) continue;
    try {
      auto outgoing = entry.vm->take_outgoing();
      if (!outgoing) continue;
      if (outgoing->empty() || outgoing->size() > max_message) continue;
      session->last_outgoing = std::move(*outgoing);
      session->last_display = entry.id;
      const auto current = entry.vm->message_generation();
      entry.generation = current;
      session->next = (index + 1) % count;
      *display = session->last_display.c_str();
      *bytes = session->last_outgoing.data();
      *length = session->last_outgoing.size();
      *generation = current;
      return 1;
    } catch (const std::exception &error) {
      session->retire(entry, error.what());
    } catch (...) {
      session->retire(entry, "take outgoing failed");
    }
  }
  return 0;
}

int cw_ui_display_faulted(CWUiSession *session, const char *display) {
  if (!session || !display) return 1;
  const auto *entry = session->find(display);
  return !entry || entry->faulted || !entry->vm;
}

void cw_ui_stop_display(CWUiSession *session, const char *display) {
  if (!session || !display) return;
  if (auto *entry = session->find(display)) session->retire(*entry, "stopped");
}

const char *cw_ui_error(CWUiSession *session, const char *display) {
  if (!session || !display) return "invalid UI session";
  const auto *entry = session->find(display);
  if (!entry) return "unknown display";
  return entry->error.empty() ? "" : entry->error.c_str();
}

uint64_t cw_ui_message_generation(CWUiSession *session, const char *display) {
  if (!session || !display) return 0;
  auto *entry = session->find(display);
  if (!entry) return 0;
  if (entry->vm && !entry->faulted) {
    try {
      entry->generation = entry->vm->message_generation();
    } catch (...) {
    }
  }
  return entry->generation;
}
