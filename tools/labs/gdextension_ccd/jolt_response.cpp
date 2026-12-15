// JOLT-01A: isolated two-body response laboratory, no live APEX authority.
// Original APEX meshes and nonlinear CCD are not used/replaced by spheres.
#include <Jolt/Jolt.h>
#include <Jolt/RegisterTypes.h>
#include <Jolt/Core/Factory.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Core/JobSystemThreadPool.h>
#include <Jolt/Physics/PhysicsSettings.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Collision/Shape/SphereShape.h>
#include <Jolt/Physics/Collision/ContactListener.h>
#include <atomic>
#include <cmath>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <string>
#include <array>
using namespace JPH;
class Broad final : public BroadPhaseLayerInterface {
public:
 uint GetNumBroadPhaseLayers() const override {return 1;}
 BroadPhaseLayer GetBroadPhaseLayer(ObjectLayer) const override {return BroadPhaseLayer(0);}
#if defined(JPH_EXTERNAL_PROFILE) || defined(JPH_PROFILE_ENABLED)
 const char* GetBroadPhaseLayerName(BroadPhaseLayer) const override {return "LAB";}
#endif
};
class ObjectFilter final : public ObjectLayerPairFilter {
public: bool ShouldCollide(ObjectLayer a,ObjectLayer b) const override {return a==0&&b==0;}
};
class BroadFilter final : public ObjectVsBroadPhaseLayerFilter {
public: bool ShouldCollide(ObjectLayer a,BroadPhaseLayer b) const override {return a==0&&b==BroadPhaseLayer(0);}
};
class ContactCount final : public ContactListener {
public:
 std::atomic<unsigned> added{0};
 void OnContactAdded(const Body&,const Body&,const ContactManifold&,ContactSettings&) override {++added;}
};
struct Case {int id;float m1,m2,u1,u2,e,y;};
constexpr int steps=480;
constexpr float dt=1.f/480.f;
static bool run(const Case& c,int workers,std::ostream& out){
 Broad broad; ObjectFilter objects; BroadFilter filter; ContactCount listener;
 TempAllocatorImpl temp(8*1024*1024);
 JobSystemThreadPool jobs(cMaxPhysicsJobs,cMaxPhysicsBarriers,workers-1);
 PhysicsSystem sys;
 sys.Init(32,0,128,128,broad,filter,objects);
 auto cfg=sys.GetPhysicsSettings();cfg.mDeterministicSimulation=true;
 sys.SetPhysicsSettings(cfg);sys.SetGravity(Vec3::sZero());
 sys.SetContactListener(&listener);
 auto& bi=sys.GetBodyInterface();
 auto spawn=[&](float mass,float x,float y,float u){
   BodyCreationSettings s(new SphereShape(.5f),RVec3(x,y,0),Quat::sIdentity(),EMotionType::Dynamic,0);
   s.mLinearDamping=0;s.mAngularDamping=0;s.mFriction=0;s.mRestitution=c.e;
   s.mAllowSleeping=false;s.mGravityFactor=0;s.mMotionQuality=EMotionQuality::Discrete;
   s.mOverrideMassProperties=EOverrideMassProperties::CalculateInertia;
   s.mMassPropertiesOverride.mMass=mass;
   auto id=bi.CreateAndAddBody(s,EActivation::Activate);
   if(!id.IsInvalid())bi.SetLinearVelocity(id,Vec3(u,0,0));
   return id;
 };
 const BodyID a=spawn(c.m1,-1.5f,0,c.u1),b=spawn(c.m2,1.5f,c.y,c.u2);
 if(a.IsInvalid()||b.IsInvalid())return false;
 sys.OptimizeBroadPhase();
 for(int step=0;step<=steps;++step){
   if(step&&sys.Update(dt,1,&temp,&jobs)!=EPhysicsUpdateError::None)return false;
   out<<c.id<<','<<step;
   for(BodyID id:{a,b}){
     auto x=bi.GetCenterOfMassPosition(id);
     auto v=bi.GetLinearVelocity(id);
     auto w=bi.GetAngularVelocity(id);
     for(double z:{double(x.GetX()),double(x.GetY()),double(x.GetZ()),double(v.GetX()),double(v.GetY()),double(v.GetZ()),double(w.GetX()),double(w.GetY()),double(w.GetZ())}){
       if(!std::isfinite(z))return false;
       out<<','<<z;
     }
   }
   out<<','<<listener.added.load()<<'\n';
 }
 for(BodyID id:{a,b}){bi.RemoveBody(id);bi.DestroyBody(id);}
 return bool(out);
}
int main(int argc,char** argv){
#ifndef JPH_DOUBLE_PRECISION
 std::cerr<<"JOLT-01A requires JPH_DOUBLE_PRECISION\n";return 2;
#endif
 if(argc!=4)return 2;
 const std::string mode=argv[2];
 const int workers=mode=="1"?1:mode=="2"?2:mode=="4"?4:0;
 if(!workers)return 2;
 std::ifstream in(argv[1]);std::ofstream out(argv[3]);
 if(!in||!out)return 2;
 RegisterDefaultAllocator();Factory::sInstance=new Factory();RegisterTypes();
 out<<std::setprecision(17);
 out<<"case,step,x1,y1,z1,vx1,vy1,vz1,wx1,wy1,wz1,x2,y2,z2,vx2,vy2,vz2,wx2,wy2,wz2,contacts\n";
 Case c{};int n=0;bool ok=true;
 while(in>>c.id>>c.m1>>c.m2>>c.u1>>c.u2>>c.e>>c.y){
   if(c.id!=n||c.m1<=0||c.m2<=0||c.e<0||c.e>1||!run(c,workers,out)){ok=false;break;}
   ++n;
 }
 ok=ok&&in.eof()&&n==8&&bool(out);
 UnregisterTypes();delete Factory::sInstance;Factory::sInstance=nullptr;
 std::cout<<"APEX_JOLT_NATIVE {\"status\":\""<<(ok?"PASS":"FAIL")<<"\",\"cases\":"<<n<<",\"workers\":"<<workers<<",\"steps\":"<<steps<<",\"position_bytes\":"<<sizeof(Real)<<",\"velocity_bytes\":"<<sizeof(float)<<"}\n";
 return ok?0:1;
}
