#!/usr/bin/env bash

# Stop execution on any error
# Note: we can override this in the Dockerfile RUN command with an || true.
#       which is useful for debugging
set -e

manifestJsonFile="/tmp/workdir/generated_build_manifest.json"
manifestJsonVersionsFile="/tmp/workdir/generated_build_versions_manifest.json"

OS_NAME=$(uname -s)
is_ubuntu=false
is_alpine=false
if [[ "$OS_NAME" == "Linux" ]]; then
    if grep -q "Ubuntu" /etc/os-release; then
        is_ubuntu=true
    elif grep -q "Alpine Linux" /etc/alpine-release; then
        is_alpine=true
    fi
fi

ARCH=$(uname -m)
is_x86=false
if [[ "$ARCH" == "x86_64" ]]; then
    is_x86=true
fi
######################### Callback build functions #########################
build_rubberband() {
    meson setup build --prefix="${PREFIX}" --libdir=lib --default-library=shared \
        -Dfft=builtin -Dresampler=builtin \
        -Dcmdline=disabled -Dtests=disabled -Djni=disabled \
        -Dladspa=disabled -Dlv2=disabled -Dvamp=disabled && \
    ninja -C build && \
    ninja -C build install
}

build_libopencore-amr() {
    ./configure --prefix="${PREFIX}" --enable-shared
    make
    make install
}

build_libx264() {
    ./configure --prefix="${PREFIX}" --enable-shared --enable-pic --disable-cli
    make
    make install
}

build_libx265() {
    # CMake 4 removed support for these OLD policies.
    sed -i -E 's/(CMP0025|CMP0054) OLD/\1 NEW/g' source/CMakeLists.txt
    cd build/linux
    sed -i "/-DEXTRA_LIB/ s/$/ -DCMAKE_INSTALL_PREFIX=\${PREFIX}/" multilib.sh
    sed -i "/^cmake/ s/$/ -DENABLE_CLI=OFF/" multilib.sh
    if [ "$is_x86" = false ]; then
        sed -i "/^cmake/ s/$/ -DENABLE_ASSEMBLY=OFF/" multilib.sh
    fi
    CMAKE_POLICY_VERSION_MINIMUM=3.5 ./multilib.sh
    make -C 8bit install
}

build_libogg() {
    ./configure --prefix="${PREFIX}" --enable-shared
    make
    make install
}

build_libopus() {
    ./configure --prefix="${PREFIX}" --enable-shared
    make
    make install
}

build_libvorbis() {
    ./configure --prefix="${PREFIX}" --with-ogg="${PREFIX}" --enable-shared
    make
    make install
    # https://gitlab.xiph.org/xiph/vorbis
    # cmake -G YOUR-PROJECT-GENERATOR -DBUILD_SHARED_LIBS=1 -DCMAKE_INSTALL_PREFIX="${PREFIX}" .
    # make
    # make install
}

build_libvpx() {
    local data=$(jq -r '.[] | select(.library_name == "libvpx")' $manifestJsonFile)
    local dir=$(echo "$data" | jq -r '.build_dir')
    local vpx_version=$(jq -r '.["libvpx"]' $manifestJsonVersionsFile)
    if [ -n "$vpx_version" ] && [[ "$vpx_version" != "null" ]]; then
        echo "Building [libvpx-${vpx_version}] in [${dir}]"
    else
        echo "Error: libvpx version is empty or unset"
    fi
    version="v${vpx_version}"
    git -C libvpx pull 2> /dev/null || git clone --branch ${version} --depth 1 https://chromium.googlesource.com/webm/libvpx.git
    cd libvpx
    pwd
    local vpx_configure_flags="--prefix=${PREFIX} --disable-examples --disable-unit-tests --enable-vp9-highbitdepth --enable-pic --enable-shared"
    if [ "$is_x86" = true ]; then
        vpx_configure_flags="${vpx_configure_flags} --as=yasm"
    fi
    ./configure ${vpx_configure_flags}
    make
    make install
}

build_libwebp() {
    ./configure --prefix="${PREFIX}" --enable-shared && \
    make && \
    make install
}

build_libmp3lame() {
    local nasm_flag="--enable-nasm"
    if [ "$is_x86" = false ]; then
        nasm_flag="--disable-nasm"
    fi
    ./configure --prefix="${PREFIX}" --bindir="${PREFIX}/bin" --enable-shared ${nasm_flag} --disable-frontend && \
    make && \
    make install
}


build_libxvid() {
    # read doc/INSTALL
    cd build/generic
    ./configure --help
    echo "Now guess"
    # Xvid defines bool itself, which conflicts with the C23 keyword.
    CFLAGS="${CFLAGS:+${CFLAGS} }-std=gnu17" ./configure --prefix="${PREFIX}" --bindir="${PREFIX}/bin --enable-shared"
    make
    make install
}

build_libfdk-aac() {
    autoreconf -fiv && \
    ./configure --prefix="${PREFIX}" --enable-shared
    make
    make install
}

build_openjpeg() {
    cmake -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="${PREFIX}" . && \
    make && \
    make install
}

build_freetype() {
    ./configure --prefix="${PREFIX}" --disable-static --enable-shared && \
    make && \
    make install
}

build_libvidstab() {
    cmake -DCMAKE_INSTALL_PREFIX="${PREFIX}" . && \
    make && \
    make install
}

build_fribidi() {
    # Currently broken, need to fix
    # sed -i 's/^SUBDIRS =.*/SUBDIRS=gen.tab charset lib bin/' Makefile.am
    # ./bootstrap --no-config --auto
    ./configure --prefix="${PREFIX}" --disable-static --enable-shared
    make -j1
    make install
}

build_fontconfig() {
    if [ "${FONTCONFIG_USE_AUTOTOOLS:-false}" = true ]; then
        ./configure --prefix="${PREFIX}" --disable-static --enable-shared --disable-docs --disable-nls && \
        make && \
        make install
        return $?
    fi

    meson setup build --prefix="${PREFIX}" --default-library=shared && \
    ninja -C build && \
    ninja -C build install
}

build_libass() {
    ./autogen.sh && \
    ./configure --prefix="${PREFIX}" --disable-static --enable-shared && \
    make && \
    make install
}

build_kvazaar() {
    # ./autogen.sh && \
    ./configure --prefix="${PREFIX}" --disable-static --enable-shared && \
    make && \
    make install
}

# aom is a git clone ( to get source, so not in the loop using the callback function)
build_aom() {
    local data=$(jq -r '.[] | select(.library_name == "aom")' $manifestJsonFile)
    local dir=$(echo "$data" | jq -r '.build_dir')
    local aom_version=$(jq -r '.["aom"]' $manifestJsonVersionsFile)  # Access value with key "aom"
    if [ -n "$aom_version" ] && [[ "$aom_version" != "null" ]]; then
        echo "Building [aom-${aom_version}] in [${dir}]"
    else
        echo "Error: aom version is empty or unset"
    fi
    version="v${aom_version}"
    git clone --branch ${version} --depth 1 https://aomedia.googlesource.com/aom ${dir} && \
    cd ${dir} && \
    mkdir -p ./aom_build && \
    cd ./aom_build && \
    local nasm_flag="-DENABLE_NASM=on"
    if [ "$is_x86" = false ]; then
        nasm_flag="-DENABLE_NASM=off"
    fi
    # aomenc needs the POSIX declarations for fseeko and ftello on musl.
    CFLAGS="${CFLAGS:+${CFLAGS} }-D_POSIX_C_SOURCE=200809L" \
        cmake -G "Unix Makefiles" -DCMAKE_INSTALL_PREFIX="${PREFIX}" -DBUILD_SHARED_LIBS=1 ${nasm_flag} .. && \
    make && \
    make install
}

build_nvidia-codec-headers() {
    local dir=${1}
	# git clone https://github.com/FFmpeg/nv-codec-headers ${dir}
	# git checkout n${NVIDIA_HEADERS_VERSION}
	make PREFIX="${PREFIX}"
	make install PREFIX="${PREFIX}"
}

build_libsvtav1() {
    # The bundled cpuinfo declares a policy version no longer supported by CMake 4.
    cd Build && \
    CMAKE_POLICY_VERSION_MINIMUM=3.5 \
        cmake -G "Unix Makefiles" -DCMAKE_INSTALL_PREFIX="${PREFIX}" -DCMAKE_BUILD_TYPE=Release -DBUILD_DEC=OFF -DBUILD_SHARED_LIBS=OFF .. && \
    make && \
    make install
}

build_xorg-macros() {
    dir=${1}
    ./configure --srcdir=${dir} --prefix="${PREFIX}" && \
    make && \
    make install
}

build_xorgproto() {
    meson setup build --prefix="${PREFIX}" && \
    ninja -C build && \
    ninja -C build install
}

build_libxau() {
    dir=${1}
    ./configure --srcdir=${dir} --prefix="${PREFIX}" && \
    make && \
    make install
}

build_libpthread-stubs() {
    ./configure --prefix="${PREFIX}" && \
    make && \
    make install
}

build_libxml2() {
    ./autogen.sh --prefix="${PREFIX}" --with-ftp=no --with-http=no --with-python=no && \
    make && \
    make install
}

build_libbluray() {
    ## libbluray - Requires libxml, freetype, and fontconfig
    ./configure --prefix="${PREFIX}" --disable-examples --disable-bdjava-jar --disable-static --enable-shared && \
    make && \
    make install
}

build_libzmq() {
    ./autogen.sh && \
    ./configure --prefix="${PREFIX}" && \
    make && \
    make install
}

# another special, code clone situation ( actually currently using the tarball build approach )
build_libpng() {
    local dir = "/tmp/png"
    # local libpng_version=$(jq -r '.["libpng"]' $manifestJsonVersionsFile)  # Access value with key "libpng"
    # git clone https://git.code.sf.net/p/libpng/code ${dir} -b v${libpng_version} --depth 1 && \
    ./autogen.sh && \
    ./configure --prefix="${PREFIX}" && \
    make check && \
    make install
}

build_libaribb24() {
    autoreconf -fiv && \
    ./configure CFLAGS="-I${PREFIX}/include -fPIC" --prefix="${PREFIX}" && \
    make && \
    make install
}

build_zimg() {
    ./autogen.sh && \
    ./configure --prefix="${PREFIX}" --enable-shared  && \
    make && \
    make install
}

# Dependancy on libogg
build_libtheora() {
    ./configure --prefix="${PREFIX}" --with-ogg="${PREFIX}" --enable-shared --disable-examples
    make
    make install
}

build_libsrt() {
    # SRT 1.5.3 declares a policy version no longer supported by CMake 4.
    CMAKE_POLICY_VERSION_MINIMUM=3.5 cmake -DCMAKE_INSTALL_PREFIX="${PREFIX}" . && \
    make && \
    make install
}

build_libvmaf() {
    # https://github.com/Netflix/vmaf/issues/788#issuecomment-756098059
    mkdir ./libvmaf/build
    cd ./libvmaf/build
    meson setup -Denable_tests=false -Denable_docs=false --buildtype=release --default-library=static --prefix "${PREFIX}" .. && \
    # meson setup -Denable_tests=false -Denable_docs=false --buildtype=release --default-library=shared --prefix "${PREFIX}" ..
    ninja
    ninja install
}

build_whisper() {
    cmake -B build -S . \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=${PREFIX} \
        -DGGML_STATIC=OFF

    cmake --build build -j$(nproc)

    mkdir -p ${PREFIX}/include ${PREFIX}/lib ${PREFIX}/lib/pkgconfig
    cp -av include/whisper.h ggml/include/ggml*.h ${PREFIX}/include/
    find ./build -name "*.so*" -exec cp -av {} ${PREFIX}/lib/ \;
    cp ./build/whisper.pc ${PREFIX}/lib/pkgconfig/
}




build_ffmpeg() {
    # Here is a list of things that we enable in the ffmpeg build: that are not in the
    # track configuration guide: https://trac.ffmpeg.org/wiki/CompilationGuide/Ubuntu#FFmpeg
    # --enable-fontconfig
    # --enable-libaribb24
    # --enable-libbluray
    # --enable-libkvazaar
    # --enable-libopencore-amrnb
    # --enable-libopencore-amrwb
    # --enable-libopenjpeg
    # --enable-libsrt
    # --enable-libtheora
    # --enable-libvmaf
    # --enable-libwebp
    # --enable-libxvid
    # --enable-libzimg
    # --enable-libzmq
    # --enable-openssl
    # --enable-postproc
    # --enable-small
    # --enable-version3

    ./configure --disable-debug \
        --disable-doc \
        --disable-ffplay \
        --enable-cuda \
        --enable-cuda-nvcc \
        --enable-cuvid \
        --enable-fontconfig \
        --enable-gpl \
        --enable-libaom \
        --enable-libaribb24 \
        --enable-libass \
        --enable-libbluray \
        --enable-libdav1d \
        --enable-libfdk-aac \
        --enable-libfontconfig \
        --enable-libfreetype \
        --enable-libfribidi \
        --enable-libharfbuzz \
        --enable-libkvazaar \
        --enable-libmp3lame \
        --enable-libnpp \
        --enable-libopencore-amrnb \
        --enable-libopencore-amrwb \
        --enable-libopenjpeg \
        --enable-libopus \
        --enable-librubberband \
        --enable-libsrt \
        --enable-libsvtav1 \
        --enable-libtheora \
        --enable-libvidstab \
        --enable-libvmaf \
        --enable-libvorbis \
        --enable-libvpx \
        --enable-libwebp \
        --enable-libx264 \
        --enable-libx265 \
        --enable-libxvid \
        --enable-libzimg \
        --enable-libzmq \
        --enable-nonfree \
        --enable-nvenc \
        --enable-openssl \
        --enable-shared \
        --enable-small \
        --enable-version3 \
        --enable-whisper \
        --extra-cflags="-I${PREFIX}/include -I${PREFIX}/include/ffnvcodec -I/usr/local/cuda/include/ -I/usr/include/x86_64-linux-gnu -I/usr/include/aarch64-linux-gnu" \
        --extra-ldflags="-L${PREFIX}/lib -L/usr/local/cuda/lib64 -L/usr/local/cuda/lib32/ -L/usr/lib/x86_64-linux-gnu -L/usr/lib/aarch64-linux-gnu -L/usr/lib" \
        --extra-ldflags=-L/opt/ffmpeg/lib/aarch64-linux-gnu \
        --extra-ldflags=-L/opt/ffmpeg/lib/x86_64-linux-gnu \
        --extra-libs=-ldl \
        --extra-libs=-lm \
        --extra-libs=-lpthread \
        --ld=g++ \
        --prefix="${PREFIX}" && \
    make && \
    make install && \
    make tools/zmqsend && cp -av tools/zmqsend ${PREFIX}/bin/ && \
    make distclean && \
    hash -r && \
    cd tools && \
    make qt-faststart && cp qt-faststart ${PREFIX}/bin/
}
######################### Helper functions #########################
extract_tarball() {
    local tarball_name=$1
    # grab the extension of the tarball
    local extension="${tarball_name##*.}"
    # tar extraction args: -z, -j, -J, --lzma  Compress archive with gzip/bzip2/xz/lzma
    if [ "$extension" == "gz" ]; then
        tar -zx --strip-components=1 -f ${tarball_name}
    elif [ "$extension" == "bz2" ]; then
        tar -jx --strip-components=1 -f ${tarball_name}
    elif [ "$extension" == "xz" ]; then
        tar -Jx --strip-components=1 -f ${tarball_name}
    else
        echo "Error while extract_tarball, got an unknown extension: $extension"
    fi
}

build_support_libraries() {
    local librariesRaw="$(jq -r '.[] | .library_name' $manifestJsonFile)"
    local libs=( $librariesRaw )
    for i in "${!libs[@]}"; do
        lib_name=${libs[$i]}
        # handle the clone source case's ( there are only two )
        # if [ "$lib_name" == "libsvtav1" ]; then
        #     echo "-------------------- Running callback: build_aom --------------------"
        #     echo "Building 'aom' before we build $lib_name"
        #     build_aom
        # fi
        # ffmpeg is in the lib_name string then the callback name is build_ffmpeg
        callback_lib_name=${lib_name}
        if [[ "$lib_name" == *"ffmpeg"* ]]; then
            # take out the version numbers
            callback_lib_name="ffmpeg"
        fi

        local data=$(jq -r '.[] | select(.library_name == "'${lib_name}'")' $manifestJsonFile)
        build_dir=$(echo "$data" | jq -r '.build_dir')
        tarball_name=$(echo "$data" | jq -r '.tarball_name')
        sha256sum=$(echo "$data" | jq -r '.sha256sum')

        echo "Building $lib_name: from ${build_dir}/$tarball_name"
        cd $build_dir
        extract_tarball $tarball_name
        if [ -n "$sha256sum" ] && [[ "$sha256sum" != "null" ]]; then
            echo "Checking sha256sum for $tarball_name"
            echo $sha256sum | sha256sum --check
        fi
        # make a callback function to build the library
        # if anything fails, we will exit with a non-zero status
        echo "-------------------- Running callback: build_${lib_name} --------------------"
        build_${callback_lib_name} ${build_dir}
        echo "Finished building $lib_name removing build directory [${build_dir}]"
        cd /tmp/workdir
        rm -rf $build_dir
    done
}

build_support_libraries
