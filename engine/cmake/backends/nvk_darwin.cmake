# Native x86_64 Mach-O CUDA objects and runtime, provided by the NVK SDK.
if(NOT APPLE OR NOT CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|AMD64)$")
  message(FATAL_ERROR "Hackintosh CUDA requires x86_64 macOS")
endif()
if(NOT CMAKE_CUDA_ARCHITECTURES MATCHES "^(86|89|120)$")
  message(FATAL_ERROR "Select one GPU architecture supported by compile-cu-object: 86, 89 or 120")
endif()

set(Q4LITE_NVK_SDK "" CACHE PATH "Root of the Hackintosh CUDA SDK")
foreach(required_file
    bin/compile-cu-object
    bin/libcuda_nvk.dylib
    bin/libcudart_nvk.dylib
    tests/pytorch-toolchain/nvk-clang-cuda-rules.cmake)
  if(NOT EXISTS "${Q4LITE_NVK_SDK}/${required_file}")
    message(FATAL_ERROR "Missing ${required_file}. Set Q4LITE_NVK_SDK to the extracted CUDA SDK.")
  endif()
endforeach()
if(NOT EXISTS "${CUDAToolkit_ROOT}/include/cuda_runtime.h" OR
   NOT EXISTS "${CUDAToolkit_ROOT}/nvvm/libdevice/libdevice.10.bc")
  message(FATAL_ERROR "Set CUDAToolkit_ROOT to a staged CUDA toolkit containing NVIDIA headers and libdevice")
endif()

set(NVK_DARWIN_CUDA ON)
set(CMAKE_CUDA_RUNTIME_LIBRARY None)
set(CMAKE_USER_MAKE_RULES_OVERRIDE_CUDA
    "${Q4LITE_NVK_SDK}/tests/pytorch-toolchain/nvk-clang-cuda-rules.cmake")
enable_language(CUDA)
# Darwin Clang's --offload-arch is dropped by the SDK object wrapper. Pass
# the wrapper's target explicitly so a non-Ampere build embeds its own cubins.
add_compile_options("$<$<COMPILE_LANGUAGE:CUDA>:--cuda-gpu-arch=sm_${CMAKE_CUDA_ARCHITECTURES}>")
add_library(CUDA::cudart SHARED IMPORTED)
set_target_properties(CUDA::cudart PROPERTIES
  IMPORTED_LOCATION "${Q4LITE_NVK_SDK}/bin/libcudart_nvk.dylib"
  INTERFACE_INCLUDE_DIRECTORIES "${CUDAToolkit_ROOT}/include"
  INTERFACE_COMPILE_DEFINITIONS STRATA_USE_NVK_CUDA=1
  INTERFACE_LINK_OPTIONS "-Wl,-ld_classic;-Wl,-no_fixup_chains")
add_library(CUDA::cuda_driver SHARED IMPORTED)
set_target_properties(CUDA::cuda_driver PROPERTIES
  IMPORTED_LOCATION "${Q4LITE_NVK_SDK}/bin/libcuda_nvk.dylib")
target_link_libraries(CUDA::cudart INTERFACE CUDA::cuda_driver)
