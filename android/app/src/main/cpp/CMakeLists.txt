cmake_minimum_required(VERSION 3.22)
set(ANDROID_STL c++_shared)
project(moss_llm LANGUAGES CXX)

get_filename_component(MOSS_ANDROID_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../../.." ABSOLUTE)
if(NOT DEFINED MNN_DEP_DIR)
  set(MNN_DEP_DIR "${MOSS_ANDROID_ROOT}/mnn-android")
endif()
if(NOT DEFINED MNN_SRC_DIR)
  set(MNN_SRC_DIR "${MOSS_ANDROID_ROOT}/mnn-src")
endif()
if(NOT EXISTS "${MNN_SRC_DIR}/transformers/llm/engine/include/llm/llm.hpp")
  message(FATAL_ERROR "Missing MNN public header: ${MNN_SRC_DIR}/transformers/llm/engine/include/llm/llm.hpp")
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

