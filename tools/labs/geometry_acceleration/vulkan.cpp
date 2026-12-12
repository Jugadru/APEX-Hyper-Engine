// GAL-11: Vulkan binary64 region lookup, not physical collision solving.
#define GAL_SPATIAL_NO_MAIN
#include "spatial.cpp"
#undef GAL_SPATIAL_NO_MAIN
#include <vulkan/vulkan.h>
namespace gpu11 {
using namespace gal;
using spatial10::Hits;using spatial10::Queries;using spatial10::probes;using spatial10::elapsed;
constexpr int arms=3;
std::atomic<unsigned> validation_errors{0};
VKAPI_ATTR VkBool32 VKAPI_CALL debug_cb(VkDebugUtilsMessageSeverityFlagBitsEXT severity,VkDebugUtilsMessageTypeFlagsEXT,const VkDebugUtilsMessengerCallbackDataEXT* data,void*){
 if(severity&VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT){++validation_errors;std::cerr<<"GAL_VK_VALIDATION_ERROR "<<data->pMessage<<"\n";}
 return VK_FALSE;
}
void vkcheck(VkResult r,const char* what){if(r!=VK_SUCCESS)throw std::runtime_error(std::string(what)+" VkResult="+std::to_string(r));}
struct Buffer{VkBuffer buffer=VK_NULL_HANDLE;VkDeviceMemory memory=VK_NULL_HANDLE;void* mapped=nullptr;VkDeviceSize bytes=0,allocated=0;uint32_t flags=0;};
struct Timing{uint64_t ns=0,pack=0,dispatch=0,read=0;double device_ns=0;};
struct Vulkan{
 VkInstance instance=VK_NULL_HANDLE;VkDebugUtilsMessengerEXT messenger=VK_NULL_HANDLE;
 VkPhysicalDevice physical=VK_NULL_HANDLE;VkDevice device=VK_NULL_HANDLE;VkQueue queue=VK_NULL_HANDLE;
 VkPhysicalDeviceProperties props{};VkPhysicalDeviceMemoryProperties mem{};
 VkCommandPool pool=VK_NULL_HANDLE;VkCommandBuffer cmd=VK_NULL_HANDLE;VkFence fence=VK_NULL_HANDLE;
 VkDescriptorSetLayout set_layout=VK_NULL_HANDLE;VkDescriptorPool desc_pool=VK_NULL_HANDLE;VkDescriptorSet set=VK_NULL_HANDLE;
 VkPipelineLayout layout=VK_NULL_HANDLE;VkPipeline pipeline=VK_NULL_HANDLE;VkShaderModule shader=VK_NULL_HANDLE;
 VkQueryPool timestamps=VK_NULL_HANDLE;uint32_t family=0,valid_bits=0;
 Buffer bounds,queries,flags;
 uint32_t max_cars=0,max_faces=0;
 ~Vulkan(){
  if(device){
   vkDeviceWaitIdle(device);
   if(timestamps)vkDestroyQueryPool(device,timestamps,nullptr);
   if(fence)vkDestroyFence(device,fence,nullptr);
   if(pool)vkDestroyCommandPool(device,pool,nullptr);
   if(pipeline)vkDestroyPipeline(device,pipeline,nullptr);
   if(shader)vkDestroyShaderModule(device,shader,nullptr);
   if(layout)vkDestroyPipelineLayout(device,layout,nullptr);
   if(desc_pool)vkDestroyDescriptorPool(device,desc_pool,nullptr);
   if(set_layout)vkDestroyDescriptorSetLayout(device,set_layout,nullptr);
   for(Buffer* b:{&bounds,&queries,&flags}){
    if(b->mapped)vkUnmapMemory(device,b->memory);
    if(b->buffer)vkDestroyBuffer(device,b->buffer,nullptr);
    if(b->memory)vkFreeMemory(device,b->memory,nullptr);
   }
   vkDestroyDevice(device,nullptr);
  }
  if(messenger){auto fn=reinterpret_cast<PFN_vkDestroyDebugUtilsMessengerEXT>(vkGetInstanceProcAddr(instance,"vkDestroyDebugUtilsMessengerEXT"));if(fn)fn(instance,messenger,nullptr);}
  if(instance)vkDestroyInstance(instance,nullptr);
 }
 Vulkan()=default;Vulkan(const Vulkan&)=delete;Vulkan& operator=(const Vulkan&)=delete;
 void make_buffer(Buffer& b,VkDeviceSize size){
  require(size>0&&size<=props.limits.maxStorageBufferRange,"storage buffer range");
  b.bytes=size;
  VkBufferCreateInfo ci{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};ci.size=size;ci.usage=VK_BUFFER_USAGE_STORAGE_BUFFER_BIT;ci.sharingMode=VK_SHARING_MODE_EXCLUSIVE;
  vkcheck(vkCreateBuffer(device,&ci,nullptr,&b.buffer),"buffer");
  VkMemoryRequirements req{};vkGetBufferMemoryRequirements(device,b.buffer,&req);
  uint32_t type=mem.memoryTypeCount;
  constexpr auto need=VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT|VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
  for(uint32_t i=0;i<mem.memoryTypeCount;++i)if((req.memoryTypeBits&(1u<<i))&&(mem.memoryTypes[i].propertyFlags&need)==need){type=i;break;}
  require(type<mem.memoryTypeCount,"host visible coherent memory unavailable");
  b.flags=mem.memoryTypes[type].propertyFlags;b.allocated=req.size;
  VkMemoryAllocateInfo ai{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};ai.allocationSize=req.size;ai.memoryTypeIndex=type;
  vkcheck(vkAllocateMemory(device,&ai,nullptr,&b.memory),"allocate");
  vkcheck(vkBindBufferMemory(device,b.buffer,b.memory,0),"bind");
  vkcheck(vkMapMemory(device,b.memory,0,VK_WHOLE_SIZE,0,&b.mapped),"map");
 }
 void init(const char* file,uint32_t cars,uint32_t faces_count){
  require(cars>0&&cars<=64&&faces_count>0&&faces_count<=faces,"capacity");
  max_cars=cars;max_faces=faces_count;
  sched08::Affinity affinity; // driver creation sees same allowed CPU set
  VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO};app.pApplicationName="APEX GAL-11";app.apiVersion=VK_API_VERSION_1_1;
  const char* layers[]={"VK_LAYER_KHRONOS_validation"};const char* extensions[]={VK_EXT_DEBUG_UTILS_EXTENSION_NAME};
  VkDebugUtilsMessengerCreateInfoEXT dbg{VK_STRUCTURE_TYPE_DEBUG_UTILS_MESSENGER_CREATE_INFO_EXT};
  dbg.messageSeverity=VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT;dbg.messageType=VK_DEBUG_UTILS_MESSAGE_TYPE_GENERAL_BIT_EXT|VK_DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT|VK_DEBUG_UTILS_MESSAGE_TYPE_PERFORMANCE_BIT_EXT;dbg.pfnUserCallback=debug_cb;
  VkInstanceCreateInfo ic{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};ic.pApplicationInfo=&app;ic.enabledLayerCount=1;ic.ppEnabledLayerNames=layers;ic.enabledExtensionCount=1;ic.ppEnabledExtensionNames=extensions;ic.pNext=&dbg;
  vkcheck(vkCreateInstance(&ic,nullptr,&instance),"instance");
  auto make_debug=reinterpret_cast<PFN_vkCreateDebugUtilsMessengerEXT>(vkGetInstanceProcAddr(instance,"vkCreateDebugUtilsMessengerEXT"));
  require(make_debug!=nullptr,"debug extension");vkcheck(make_debug(instance,&dbg,nullptr,&messenger),"debug messenger");
  uint32_t n=0;vkcheck(vkEnumeratePhysicalDevices(instance,&n,nullptr),"enumerate");require(n>0,"Vulkan device unavailable");
  std::vector<VkPhysicalDevice> devs(n);vkcheck(vkEnumeratePhysicalDevices(instance,&n,devs.data()),"devices");
  for(auto p:devs){
   VkPhysicalDeviceFeatures f{};vkGetPhysicalDeviceFeatures(p,&f);if(!f.shaderFloat64)continue;
   uint32_t qn=0;vkGetPhysicalDeviceQueueFamilyProperties(p,&qn,nullptr);std::vector<VkQueueFamilyProperties> qs(qn);vkGetPhysicalDeviceQueueFamilyProperties(p,&qn,qs.data());
   for(uint32_t i=0;i<qn;++i)if(qs[i].queueCount&&(qs[i].queueFlags&VK_QUEUE_COMPUTE_BIT)){physical=p;family=i;valid_bits=qs[i].timestampValidBits;break;}
   if(physical)break;
  }
  require(physical!=VK_NULL_HANDLE,"no binary64 compute device");
  vkGetPhysicalDeviceProperties(physical,&props);vkGetPhysicalDeviceMemoryProperties(physical,&mem);
  require(props.limits.maxComputeWorkGroupInvocations>=128&&props.limits.maxComputeWorkGroupSize[0]>=128,"workgroup limits");
  float priority=1.;VkDeviceQueueCreateInfo qi{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO};qi.queueFamilyIndex=family;qi.queueCount=1;qi.pQueuePriorities=&priority;
  VkPhysicalDeviceFeatures features{};features.shaderFloat64=VK_TRUE;
  VkDeviceCreateInfo di{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO};di.queueCreateInfoCount=1;di.pQueueCreateInfos=&qi;di.pEnabledFeatures=&features;
  vkcheck(vkCreateDevice(physical,&di,nullptr,&device),"device");vkGetDeviceQueue(device,family,0,&queue);
  make_buffer(bounds,VkDeviceSize(cars)*faces_count*sizeof(Box));
  make_buffer(queries,VkDeviceSize(cars)*probes*sizeof(Box));
  make_buffer(flags,VkDeviceSize(cars)*faces_count*probes*sizeof(uint32_t));
  std::array<VkDescriptorSetLayoutBinding,3> bindings{};
  for(uint32_t i=0;i<3;++i){bindings[i].binding=i;bindings[i].descriptorType=VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;bindings[i].descriptorCount=1;bindings[i].stageFlags=VK_SHADER_STAGE_COMPUTE_BIT;}
  VkDescriptorSetLayoutCreateInfo sl{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};sl.bindingCount=3;sl.pBindings=bindings.data();
  vkcheck(vkCreateDescriptorSetLayout(device,&sl,nullptr,&set_layout),"set layout");
  VkDescriptorPoolSize ps{VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,3};VkDescriptorPoolCreateInfo dp{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};dp.maxSets=1;dp.poolSizeCount=1;dp.pPoolSizes=&ps;
  vkcheck(vkCreateDescriptorPool(device,&dp,nullptr,&desc_pool),"descriptor pool");
  VkDescriptorSetAllocateInfo ds{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};ds.descriptorPool=desc_pool;ds.descriptorSetCount=1;ds.pSetLayouts=&set_layout;
  vkcheck(vkAllocateDescriptorSets(device,&ds,&set),"descriptor set");
  std::array<VkDescriptorBufferInfo,3> infos{{{bounds.buffer,0,bounds.bytes},{queries.buffer,0,queries.bytes},{flags.buffer,0,flags.bytes}}};
  std::array<VkWriteDescriptorSet,3> writes{};
  for(uint32_t i=0;i<3;++i){writes[i].sType=VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;writes[i].dstSet=set;writes[i].dstBinding=i;writes[i].descriptorCount=1;writes[i].descriptorType=VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;writes[i].pBufferInfo=&infos[i];}
  vkUpdateDescriptorSets(device,3,writes.data(),0,nullptr);
  VkPushConstantRange push{VK_SHADER_STAGE_COMPUTE_BIT,0,12};VkPipelineLayoutCreateInfo pl{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};pl.setLayoutCount=1;pl.pSetLayouts=&set_layout;pl.pushConstantRangeCount=1;pl.pPushConstantRanges=&push;
  vkcheck(vkCreatePipelineLayout(device,&pl,nullptr,&layout),"pipeline layout");
  std::ifstream f(file,std::ios::binary|std::ios::ate);require(bool(f),"SPIR-V input");auto len=f.tellg();require(len>0&&len%4==0&&len<1048576,"SPIR-V size");
  std::vector<uint32_t> words(static_cast<size_t>(len)/4);f.seekg(0);require(bool(f.read(reinterpret_cast<char*>(words.data()),len)),"SPIR-V read");
  VkShaderModuleCreateInfo sm{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};sm.codeSize=words.size()*4;sm.pCode=words.data();
  vkcheck(vkCreateShaderModule(device,&sm,nullptr,&shader),"shader");
  VkComputePipelineCreateInfo pi{VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO};pi.layout=layout;pi.stage.sType=VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;pi.stage.stage=VK_SHADER_STAGE_COMPUTE_BIT;pi.stage.module=shader;pi.stage.pName="main";
  vkcheck(vkCreateComputePipelines(device,VK_NULL_HANDLE,1,&pi,nullptr,&pipeline),"compute pipeline");
  VkCommandPoolCreateInfo cp{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};cp.flags=VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;cp.queueFamilyIndex=family;
  vkcheck(vkCreateCommandPool(device,&cp,nullptr,&pool),"command pool");
  VkCommandBufferAllocateInfo ca{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};ca.commandPool=pool;ca.level=VK_COMMAND_BUFFER_LEVEL_PRIMARY;ca.commandBufferCount=1;
  vkcheck(vkAllocateCommandBuffers(device,&ca,&cmd),"command buffer");
  VkFenceCreateInfo fc{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};vkcheck(vkCreateFence(device,&fc,nullptr,&fence),"fence");
  if(valid_bits){VkQueryPoolCreateInfo q{VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO};q.queryType=VK_QUERY_TYPE_TIMESTAMP;q.queryCount=2;vkcheck(vkCreateQueryPool(device,&q,nullptr,&timestamps),"timestamp pool");}
  require(validation_errors==0,"Vulkan initialization validation");
 }
 uint64_t allocated()const{return bounds.allocated+queries.allocated+flags.allocated;}
 void info()const{
  std::cout<<"GAL_VK_DEVICE {\"name\":"<<std::quoted(props.deviceName)<<",\"type\":"<<props.deviceType<<",\"vendor\":"<<props.vendorID<<",\"device\":"<<props.deviceID<<",\"driver\":"<<props.driverVersion<<",\"api\":"<<props.apiVersion<<",\"float64\":true,\"timestamp_bits\":"<<valid_bits<<",\"allocated_bytes\":"<<allocated()<<",\"memory_flags\":["<<bounds.flags<<","<<queries.flags<<","<<flags.flags<<"]}\n";
 }
 Timing run(const Output& boxes,const Queries& qs,Hits& out){
  require(boxes.size()==qs.size()&&boxes.size()<=max_cars,"Vulkan query shape");
  const uint32_t n=boxes.size(),f=n?boxes[0].size():0;
  require(f<=max_faces,"Vulkan face capacity");
  for(auto& b:boxes)require(b.size()==f,"uniform per-car sizes");
  out.resize(n*probes);for(auto& h:out)h.clear();
  if(!n||!f)return {};
  const uint32_t total=n*f*probes;
  auto start=Clock::now();
  for(uint32_t i=0;i<n;++i)std::memcpy(static_cast<char*>(bounds.mapped)+size_t(i)*f*sizeof(Box),boxes[i].data(),size_t(f)*sizeof(Box));
  std::memcpy(queries.mapped,qs.data(),size_t(n)*probes*sizeof(Box));
  auto packed=Clock::now();
  double device_ns=0;
  {
   sched08::Affinity affinity;
   vkcheck(vkResetFences(device,1,&fence),"reset fence");
   vkcheck(vkResetCommandBuffer(cmd,0),"reset command");
   VkCommandBufferBeginInfo bi{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};bi.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
   vkcheck(vkBeginCommandBuffer(cmd,&bi),"begin");
   VkMemoryBarrier before{VK_STRUCTURE_TYPE_MEMORY_BARRIER};before.srcAccessMask=VK_ACCESS_HOST_WRITE_BIT;before.dstAccessMask=VK_ACCESS_SHADER_READ_BIT;
   vkCmdPipelineBarrier(cmd,VK_PIPELINE_STAGE_HOST_BIT,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,0,1,&before,0,nullptr,0,nullptr);
   if(timestamps){vkCmdResetQueryPool(cmd,timestamps,0,2);vkCmdWriteTimestamp(cmd,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,timestamps,0);}
   vkCmdBindPipeline(cmd,VK_PIPELINE_BIND_POINT_COMPUTE,pipeline);vkCmdBindDescriptorSets(cmd,VK_PIPELINE_BIND_POINT_COMPUTE,layout,0,1,&set,0,nullptr);
   uint32_t params[]{f,n,total};vkCmdPushConstants(cmd,layout,VK_SHADER_STAGE_COMPUTE_BIT,0,sizeof(params),params);
   uint32_t groups=(total+127)/128,gx=std::min(groups,props.limits.maxComputeWorkGroupCount[0]),gy=(groups+gx-1)/gx;
   require(gx&&gy<=props.limits.maxComputeWorkGroupCount[1],"dispatch limits");
   vkCmdDispatch(cmd,gx,gy,1);
   if(timestamps)vkCmdWriteTimestamp(cmd,VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT,timestamps,1);
   VkMemoryBarrier after{VK_STRUCTURE_TYPE_MEMORY_BARRIER};after.srcAccessMask=VK_ACCESS_SHADER_WRITE_BIT;after.dstAccessMask=VK_ACCESS_HOST_READ_BIT;
   vkCmdPipelineBarrier(cmd,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_PIPELINE_STAGE_HOST_BIT,0,1,&after,0,nullptr,0,nullptr);
   vkcheck(vkEndCommandBuffer(cmd),"end");
   VkSubmitInfo sub{VK_STRUCTURE_TYPE_SUBMIT_INFO};sub.commandBufferCount=1;sub.pCommandBuffers=&cmd;vkcheck(vkQueueSubmit(queue,1,&sub,fence),"submit");
   vkcheck(vkWaitForFences(device,1,&fence,VK_TRUE,60000000000ULL),"wait fence");
   if(timestamps){
    uint64_t ts[2]{};vkcheck(vkGetQueryPoolResults(device,timestamps,0,2,sizeof(ts),ts,sizeof(uint64_t),VK_QUERY_RESULT_64_BIT|VK_QUERY_RESULT_WAIT_BIT),"timestamps");
    uint64_t diff=ts[1]-ts[0];if(valid_bits<64)diff&=(uint64_t(1)<<valid_bits)-1;
    device_ns=double(diff)*props.limits.timestampPeriod;
   }
  }
  auto dispatched=Clock::now();
  auto* bits=static_cast<const uint32_t*>(flags.mapped);
  for(uint32_t q=0;q<n*probes;++q)for(uint32_t k=0;k<f;++k){uint32_t bit=bits[size_t(q)*f+k];require(bit<=1,"invalid flag");if(bit)out[q].push_back(k);}
  auto end=Clock::now();require(validation_errors==0,"Vulkan validation error");
  return {elapsed(start,end),elapsed(start,packed),elapsed(packed,dispatched),elapsed(dispatched,end),device_ns};
 }
};
void parallel_scan(const Output& boxes,const Queries& qs,Hits& out){
 out.resize(boxes.size()*probes);std::vector<std::thread> workers;std::array<std::exception_ptr,4> failures{};
 size_t count=sched08::width();
 auto join=[&]{for(auto& t:workers)if(t.joinable())t.join();};
 try{
  for(size_t t=0;t<count;++t)workers.emplace_back([&,t]{
   try{parallel07::pin(parallel07::cpus[t]);
    require(std::fegetround()==FE_TONEAREST,"worker rounding");
    for(size_t i=boxes.size()*t/count;i<boxes.size()*(t+1)/count;++i)for(int p=0;p<probes;++p){
     auto& h=out[i*probes+p];h.clear();for(uint32_t k=0;k<boxes[i].size();++k)if(overlap(boxes[i][k],qs[i][p]))h.push_back(k);
    }
   }catch(...){failures[t]=std::current_exception();}
  });
 }catch(...){join();throw;}
 join();for(auto& e:failures)if(e)std::rethrow_exception(e);
}
Vulkan* directed_device=nullptr;
void check_boxes(const Output& b,const Queries& qs,int& comparisons){
 Hits ref,out;spatial10::scan(b,qs,ref);parallel_scan(b,qs,out);require(ref==out,"parallel directed parity");++comparisons;
 // Variable-size fixture: dispatch each vehicle with original IDs, no padding.
 for(size_t i=0;i<b.size();++i){
  directed_device->run(Output{b[i]},Queries{qs[i]},out);
  for(int p=0;p<probes;++p)require(out[p]==ref[i*probes+p],"Vulkan directed parity");
 }
 ++comparisons;
}
void check_gpu(const std::vector<Vehicle>& cars,int& comparisons){check_boxes(baseline(cars),spatial10::queries(cars,1),comparisons);}
void directed(const char* shader_file){
 Vulkan vk;vk.init(shader_file,1,faces);vk.info();directed_device=&vk;int comparisons=0;
 // Repeat original 192 directed fixtures with full vectors and scalar tail.
 for(int i=0;i<192;++i){
  T t=triangle(i%17,i%11);if(i%7==0)t=T{{t[0],t[0],t[0]}};
  Motion m{{double(i%5)/8.,-.25,.5},{double(i%3-1),-.5,.25},{double(i%4-2)*2.,1.,-.5},
      i<128?V{0,0,0}:V{0,double(i%2?1:-1)*.5,0},i%13==0?0.:.25};
  if(i%5==0)m.v=m.a=V{0,0,0};
  check_gpu({Vehicle{std::vector<T>(17,t),m}},comparisons);
 }
 for(size_t n:{1,2,3,4,5,7,8,9,15,16,17,31,33}){
  Vehicle v;v.m={{-0.,0.,0.},{1.,-.5,2.},{.25,-.25,.5},{.125,.5,-.25},.2};
  for(size_t i=0;i<n;++i){T t=triangle(i,0);t[0][1]=-0.;v.triangles.push_back(t);}
  check_gpu({v},comparisons);
 }
 // Seeded mixed-axis adversarial finite dyadic inputs (incl signed zero and degeneracy).
 uint64_t state=0x3065103ULL;
 auto rng=[&](){state^=state<<13;state^=state>>7;state^=state<<17;return state;};
 auto dy=[&](){return double(int(rng()%8193)-4096)/1024.;};
 for(int i=0;i<256;++i){
  Vehicle v;v.m={{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},double(i%17)/16.};
  if(i%7==0)v.m.w=V{0.,-0.,0.};
  for(int k=0;k<19;++k){T t;for(auto& p:t)for(auto& q:p)q=dy();if(k%5==0)t[2]=t[1];v.triangles.push_back(t);}
  check_gpu({v},comparisons);
 }


 // Unequal partitions, empty grid, short tails, chunk boundaries, repeat and changed shapes.
 for(int epoch=0;epoch<32;++epoch){
  std::vector<Vehicle> cars(epoch%9);
  for(size_t i=0;i<cars.size();++i){
   cars[i].m={{double(epoch)/16.,0.,0.},{1.,0.,2.},{0.,.25,0.},{.125,.5,0.},.2};
   size_t n=(i+epoch)%6==0?0:size_t(253+((i+epoch)%9)*257);
   for(size_t k=0;k<n;++k)cars[i].triangles.push_back(triangle(k,i));
  }
  check_gpu(cars,comparisons);
 }

 const Box origin{0.,-0.,0.,0.,0.,0.};double beyond=std::nextafter(guard,inf);
 for(int mode=0;mode<8;++mode){
  Output boxes(1);auto& b=boxes[0];size_t n=mode==0?0:mode==1?1:mode==2?16:mode==3?17:mode==4?33:mode==5?257:mode==6?1025:4097;
  for(size_t i=0;i<n;++i){
   if(mode<=3)b.push_back(origin);
   else if(i%7==0)b.push_back(Box{guard,0,0,guard,0,0});
   else if(i%7==1)b.push_back(Box{beyond,0,0,beyond,0,0});
   else if(i%7==2)b.push_back(Box{-100.,0.,0.,100.,0.,0.});
   else{double x=double(int(i%97)-48)/8.;b.push_back(Box{x,-.25,0.,x+.125,.25,.125});}
  }
  Queries q(1);q[0]={origin,Box{-200,-200,-200,200,200,200},Box{200,200,200,201,201,201},Box{-1,-1,-1,1,1,1},Box{guard,0,0,guard,0,0},Box{-0.,-0.,-0.,0.,0.,0.}};
  check_boxes(boxes,q,comparisons);
 }
 directed_device=nullptr;require(validation_errors==0,"directed validation");
 std::cout<<"GAL_GPU_DIRECTED {\"status\":\"PASS\",\"historical\":192,\"tail\":13,\"mixed\":256,\"partition_epochs\":32,\"spatial_adversarial\":8,\"comparisons\":"<<comparisons<<"}\n";
}
Timing execute(int arm,Vulkan* vk,const Output& b,const Queries& q,Hits& out){
 auto start=Clock::now();Timing t;
 if(arm==0)spatial10::scan(b,q,out);
 else if(arm==1)parallel_scan(b,q,out);
 else t=vk->run(b,q,out);
 t.ns=elapsed(start,Clock::now());return t;
}
void bench(const char* file,int n,int profile,int resource){
 auto cars=make(n);auto in=input_hash(cars);auto base=memory05::initial(cars);auto static_hash=output_hash(baseline(cars));Vulkan vk;
 uint64_t init_ns=0;
 if(resource<0||resource==2){auto t=Clock::now();vk.init(file,n,faces);init_ns=elapsed(t,Clock::now());vk.info();}
 std::array<Hits,arms> outputs;
 auto trial=[&](int tick,int arm,bool emit,int round,const Output& b,const Queries& q,const Hits& ref,uint64_t sweep){
  auto t=execute(arm,&vk,b,q,outputs[arm]);require(t.ns>0&&outputs[arm]==ref,"full range parity");
  if(emit)std::cout<<"GAL_GPU_SAMPLE {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"round\":"<<round<<",\"arm\":"<<arm<<",\"ns\":"<<t.ns<<",\"pack_ns\":"<<t.pack<<",\"dispatch_ns\":"<<t.dispatch<<",\"read_ns\":"<<t.read<<",\"device_ns\":"<<t.device_ns<<",\"sweep_ns\":"<<sweep<<",\"checks\":"<<spatial10::total(b)<<",\"hits\":"<<spatial10::hit_count(ref)<<",\"hit_hash\":\""<<spatial10::hits_hash(outputs[arm])<<"\",\"equal\":true}\n";
 };
 if(resource>=0){
  for(int tick=1;tick<=4;++tick){sched08::motion(cars,base,tick,profile);auto b=baseline(cars);auto q=spatial10::queries(cars,tick);Hits ref;spatial10::scan(b,q,ref);trial(tick,resource,false,0,b,q,ref,0);}
  size_t retained=outputs[resource].capacity()*sizeof(spatial10::IDs);for(auto& h:outputs[resource])retained+=h.capacity()*sizeof(uint32_t);
  struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"rss");
  std::cout<<"GAL_GPU_RESOURCE {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"arm\":"<<resource<<",\"rss_kib\":"<<u.ru_maxrss<<",\"host_result_capacity_bytes\":"<<retained<<",\"vulkan_allocated_bytes\":"<<vk.allocated()<<",\"setup_ns\":"<<init_ns<<"}\n";
 }else{
  size_t distinct=0;Box prev{};
  for(int i=-warmups;i<repeats;++i){
   int tick=i+warmups+1;sched08::motion(cars,base,tick,profile);
   auto start=Clock::now();auto b=baseline(cars);auto sweep=elapsed(start,Clock::now());auto q=spatial10::queries(cars,tick);Hits ref;spatial10::scan(b,q,ref);
   if(i>=0){if(i==0||std::memcmp(&prev,&b[0][0],sizeof(Box)))++distinct;prev=b[0][0];}
   for(int k=0;k<arms;++k){int j=i<0?k:(i+(i/arms%2?arms-1-k:k))%arms;trial(tick,j,i>=0,i,b,q,ref,sweep);}
  }
  require(distinct==repeats,"motion change");
  std::cout<<"GAL_GPU_INVENTORY {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups<<",\"degenerate\":"<<n*degenerate<<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<static_hash<<"\",\"changed_rounds\":"<<distinct<<"}\n";
 }
 for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];require(input_hash(cars)==in&&validation_errors==0,"immutable / validation");
}
}
int main(int argc,char** argv){try{
 parallel07::init();
 if(argc==3&&std::string(argv[2])=="--directed"){gpu11::directed(argv[1]);return 0;}
 bool mem=argc==6&&std::string(argv[2])=="--memory";gal::require(argc==4||mem,"usage");
 int n=std::stoi(argv[mem?3:2]),p=std::stoi(argv[mem?4:3]),arm=mem?std::stoi(argv[5]):-1;
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64,"grid");gal::require(p==0||p==1,"profile");gal::require(arm>=-1&&arm<gpu11::arms,"arm");
 gpu11::bench(argv[1],n,p,arm);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_GPU_FAIL "<<e.what()<<"\n";return 1;}}
