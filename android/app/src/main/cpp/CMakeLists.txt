cmake_minimum_required(VERSION 3.22.1)
project(cadenza_discord)

add_library(cadenza_discord SHARED discord_social_jni.cpp)
target_link_libraries(cadenza_discord log dl)
