cmake_minimum_required(VERSION 3.22)
project(moss_llm LANGUAGES CXX)

if(NOT DEFINED MNN_DEP_DIR OR NOT DEFINED MNN_SRC_DIR)
  message(FATAL_ERROR "MNN_DEP_DIR and MNN_SRC_DIR are required")
endif()

add_library(moss_llm_jni SHARED moss_llm.cpp)

set(abi_lib "${MNN_DEP_DIR}/${ANDROID_ABI}")
foreach(lib MNN llm)
  if(NOT EXISTS "${abi_lib}/lib${lib}.so")
    message(FATAL_ERROR "Missing MNN native dependency: ${abi_lib}/lib${lib}.so")
  endif()
endforeach()

target_compile_features(moss_llm_jni PRIVATE cxx_std_17)
target_include_directories(moss_llm_jni PRIVATE
  "${MNN_SRC_DIR}/include"
  "${MNN_SRC_DIR}/transformers/llm/engine/include"
)
target_link_libraries(moss_llm_jni PRIVATE
  "${abi_lib}/libMNN.so"
  "${abi_lib}/libllm.so"
  log
)
target_link_options(moss_llm_jni PRIVATE
  "-Wl,-z,max-page-size=16384"
)

