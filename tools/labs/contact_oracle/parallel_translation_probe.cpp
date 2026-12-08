// Read-only directed diagnostic using the existing APEX C++ kernel.
// Reproduce the exact triangle family of linear_lab.cpp without external libraries.
#define APEX_CCD_NO_MAIN
#include "../../native_sat_30651/ccd.cpp"
#include <iomanip>
#include <stdexcept>
int main(){try{
 if(sizeof(double)!=8||!std::numeric_limits<double>::is_iec559)return 2;
 const V z{0,0,0};const T t{{z,V{2,0,0},V{0,0,2}}};
 std::vector<std::array<double,2>> heights{{1,-1},{1,0},{1,.5},{1,2},{.25,-.5},{2,.25},{-1,1},{-1,-.25}};
 for(int i=0;i<128;++i){
  double h0=.25*(1+(i*17)%16),h1;
  switch(i%4){case 0:h1=-h0;break;case 1:h1=0;break;case 2:h1=.25*(1+(i*7)%8);break;default:h1=h0+1;break;}
  if(i%3==0){h0=-h0;h1=-h1;}heights.push_back({h0,h1});
 }
 std::cout<<std::setprecision(17);
 for(std::size_t i=0;i<heights.size();++i){
  auto h=heights[i];Row m{t,t,V{0,h[0],0},V{0,h[1]-h[0],0},z,z,z,0,inf,0};
  auto hit=sweep({m,1.,0.});
  auto again=sweep({m,1.,0.});
  if(!equal(hit,again))throw std::runtime_error("nondeterministic probe");
  const bool contact=h[0]*h[1]<=0;
  double candidate=contact?h[0]/(h[0]-h[1]):1.;
  m.t=candidate;double sampled=sample(m);
  std::cout<<"APEX_COPLANAR_NATIVE {\"id\":"<<i+8<<",\"h0\":"<<h[0]<<",\"h1\":"<<h[1]<<",\"status\":"<<int(hit.status)<<",\"lo\":"<<hit.lo<<",\"hi\":"<<hit.hi<<",\"nodes\":"<<hit.nodes<<",\"sample_candidate\":"<<candidate<<",\"sample_gap\":"<<sampled<<",\"repeat_equal\":true}\n";
 }
 return 0;
 }catch(const std::exception& e){std::cerr<<e.what()<<"\n";return 1;}}
