{ pkgs ? import <nixpkgs> {} }:

pkgs.mkShell rec {
  buildInputs = with pkgs; [
    glfw
    mesa
    libGL
    libglvnd
    libdecor
    gtk3
    clang
    shaderc
    vulkan-loader
    vulkan-headers
    vulkan-validation-layers
  ];

  # @TODO DO NOT HARDCODE PATH LIKE THIS!
  shellHook = "export PATH=$PATH:/home/emarioo/dev/vendor/odin-linux-amd64-nightly+2026-10-06";

  VK_LAYER_PATH =
    "${pkgs.vulkan-validation-layers}/share/vulkan/explicit_layer.d";

  
  LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath (with pkgs; [
    glfw
    libGL
    libglvnd
    vulkan-loader
    vulkan-validation-layers
    shaderc
    libdecor
    gtk3
  ]);


#    shellHook = ''
    # export LIBGL_DRIVERS_PATH=${pkgs.mesa}/lib/dri
    # export LD_LIBRARY_PATH=${pkgs.libGL}/lib:${pkgs.libglvnd}/lib:$LD_LIBRARY_PATH
#   '';
  # LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath [
  #   pkgs.shaderc
  # ];
}