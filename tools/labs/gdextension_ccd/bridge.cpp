// GDE-01: binary64, bounded, read-only CCD batch bridge. No game authority.
// Input row: 18 triangle coordinates, 15 motion values (o,v,acc,wa,wb),
// duration, begin. Output row: status, lower time, upper time, witness, nodes.
// Units and status semantics are identical to the existing C++ sweep.
#define APEX_CCD_NO_MAIN
#include "../../native_sat_30651/ccd.cpp"
static_assert(sizeof(double)==8 && std::numeric_limits<double>::is_iec559,
              "binary64 required");
constexpr int input_stride=35,output_stride=5,max_rows=4096;
static Hit solve(const double* a) {
    SweepRow q{}; int k=0;
    auto fill=[&](V& v){for(double& x:v)x=a[k++];};
    for(V& v:q.motion.a)fill(v);
    for(V& v:q.motion.b)fill(v);
    for(V* v:{&q.motion.o,&q.motion.v,&q.motion.acc,&q.motion.wa,&q.motion.wb})fill(*v);
    q.duration=a[k++]; q.begin=a[k++];
    return sweep(q);
}
static void encode(const Hit& h,double* d) {
    d[0]=static_cast<int>(h.status);d[1]=h.lo;d[2]=h.hi;d[3]=h.witness;d[4]=h.nodes;
}
#ifdef APEX_BRIDGE_STANDALONE
int main(int argc,char** argv) {
    if(argc!=3)return 2;
    std::uint16_t endian=1;if(*reinterpret_cast<unsigned char*>(&endian)!=1)return 2;
    std::ifstream in(argv[1],std::ios::binary);
    std::ofstream out(argv[2],std::ios::binary);
    if(!in||!out)return 2;
    std::array<double,input_stride> a{};
    std::array<double,output_stride> d{};
    int n=0;
    while(in.read(reinterpret_cast<char*>(a.data()),sizeof(a))) {
        if(++n>max_rows)return 2;
        encode(solve(a.data()),d.data());
        out.write(reinterpret_cast<const char*>(d.data()),sizeof(d));
    }
    return in.eof()&&in.gcount()==0&&n>0&&out?0:2;
}
#else
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
using namespace godot;
class ApexCcdBridge : public RefCounted {
    GDCLASS(ApexCcdBridge,RefCounted)
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("sweep_batch","rows"),&ApexCcdBridge::sweep_batch);
        ClassDB::bind_method(D_METHOD("binary64_roundtrip","values"),&ApexCcdBridge::binary64_roundtrip);
        ClassDB::bind_method(D_METHOD("contract_version"),&ApexCcdBridge::contract_version);
    }
public:
    int64_t contract_version() const {return 1;}
    PackedFloat64Array binary64_roundtrip(const PackedFloat64Array& x) const {
        if(x.size()>max_rows)return {};
        PackedFloat64Array out;
        if(out.resize(x.size())!=OK)return {};
        for(int64_t i=0;i<x.size();++i)out.set(i,x[i]);
        return out;
    }
    PackedFloat64Array sweep_batch(const PackedFloat64Array& rows) const {
        const int64_t count=rows.size();
        if(count<=0||count%input_stride||count/input_stride>max_rows)return {};
        PackedFloat64Array out;
        if(out.resize(count/input_stride*output_stride)!=OK)return {};
        const double* data=rows.ptr();
        double* dest=out.ptrw();
        for(int64_t i=0;i<count/input_stride;++i)encode(solve(data+i*input_stride),dest+i*output_stride);
        return out;
    }
};
static void init(ModuleInitializationLevel level) {
    if(level==MODULE_INITIALIZATION_LEVEL_SCENE)GDREGISTER_CLASS(ApexCcdBridge);
}
static void deinit(ModuleInitializationLevel) {}
extern "C" GDExtensionBool GDE_EXPORT apex_ccd_init(
    GDExtensionInterfaceGetProcAddress get_proc,GDExtensionClassLibraryPtr lib,
    GDExtensionInitialization* initialization) {
    GDExtensionBinding::InitObject obj(get_proc,lib,initialization);
    obj.register_initializer(init);obj.register_terminator(deinit);
    obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return obj.init();
}
#endif
