// Experimental C++17 library. Not a stable binary ABI or a collision solver.
#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <memory>
namespace apex::gal {
inline constexpr std::size_t probe_count=6,max_vehicles=128,max_triangles=28928;
using Vec=std::array<double,3>;
using Triangle=std::array<Vec,3>;
using Box=std::array<double,6>;
struct Motion{Vec o{},v{},a{},w{};double h=0;};
struct VehicleView{
 const Triangle* triangles=nullptr;
 std::size_t count=0;
 Motion motion{};
 std::array<Box,probe_count> probes{};
};
enum class Backend{automatic,scalar,avx2};
enum class Status{ok,invalid_input,not_prepared,unsupported,allocation_failed,execution_failed};
struct ResultView{
 const Box* boxes=nullptr;
 std::size_t count=0;
 std::array<const std::uint32_t*,probe_count> ids{};
 std::array<std::size_t,probe_count> hit_counts{};
};
// Noncopyable, nonmovable. Same-session calls must be serialized by caller.
// Inputs borrowed only for execute(); no background access on return.
// All result views invalidated at start of prepare() or execute(), including failure.
class Session{
 struct Impl;
 std::unique_ptr<Impl> impl_;
 public:
 explicit Session(Backend requested=Backend::automatic,unsigned workers=1);
 ~Session();
 Session(const Session&)=delete;Session& operator=(const Session&)=delete;
 Backend backend()const noexcept;
 unsigned workers()const noexcept;
 Status prepare(const std::size_t* counts,std::size_t vehicles) noexcept;
 Status execute(const VehicleView* vehicles,std::size_t count) noexcept;
 Status result(std::size_t vehicle,ResultView& out)const noexcept;
 std::size_t retained_bytes()const noexcept;
};
bool avx2_available() noexcept;
const char* status_name(Status s) noexcept;
}
