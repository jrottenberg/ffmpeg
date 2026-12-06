# Welcome to ffmpeg docker image contributing guide <!-- omit in toc -->

Thank you for investing your time in contributing to our project! Any contribution you make will be reflected on [jrottenberg/ffmpeg](https://github.com/jrottenberg/ffmpeg) 🎉.

Read our [Code of Conduct](./CODE_OF_CONDUCT.md) to keep our community approachable and respectable.

In this guide you will get an overview of the contribution workflow from opening an issue, creating a PR, reviewing, and merging the PR.


## Opening an issue

Make sure you search exisiting issues, that there is no duplicate, before opening a new one. If you are raising a bug, give enough information so we can reproduce it locally:

- Command you ran
- Observed output
- Expected output


## Creating a PR

### Local change

Before you open a PR make the change locally and verify it passes pre-commit :


```sh
pip install pre-commit
pre-commit install # inside the local checkout
pre-commit run -a # to force a run, but it will execute on commits
```

Make build changes in `templates/`, the shared build scripts, or `generate_images.py`.
CI renders build contexts from those files and `ffmpeg-versions.json`. The generated
`docker-images/` directory is ignored by Git.

To refresh the FFmpeg pins, run `./update.py`, review the diff in
`ffmpeg-versions.json`, and commit it. The updater queries endoflife.date and
selects the two newest active major versions; CI and local context generation
use the committed pins without contacting endoflife.date.

```sh
# Generate all contexts from the pinned versions
python3 generate_images.py

pre-commit run -a # recommended

# Generate and test a specific build context
python3 generate_images.py --version 9.0 --variant ubuntu2404
docker build -t my-build docker-images/9.0/ubuntu2404/
docker run --rm my-build -version
```

For an x86-only variant on an arm64 host, pass `--platform linux/amd64` to
`docker build` and `docker run`.

<details><summary>More testing notes</summary>


```
1: simply run the image: which should output the ffmpeg help
`docker run -it --rm my-build`

2: now run the image in bash
`docker run -it --rm --entrypoint=bash my-build`

In the bash shell, run the following commands
   $ ffmpeg
   $ ffmpeg -h
   $ ldd `which ffmpeg`
   Note: this next command on alipne will need to be modified to look in '/lib/' instead of '/usr/local/'
         but they are all there
   $ for i in ogg amr vorbis theora mp3lame opus vpx xvid fdk x264 x265;do echo $i; find /usr/local/ -name *$i*;done
   $ ffmpeg -buildconf
   $ ffmpeg -filters

3: Convert an avi file to an mp4 file.
   `docker run --rm -v "$PWD:$PWD" -w "$PWD" my-build -i drop_video_1.avi outfile/dv_converted.mp4`

4: Convert a asf file to an mp4
   `docker run --rm -v "$PWD:$PWD" -w "$PWD" my-build -i MU_2_Discharge_Bottle___Inlet_to_Discharge.asf outfile/mpu2_discharge_bottle_converted.mp4`

5: using a drawtext filter
   `docker run --rm -v $(pwd):$(pwd) -w $(pwd) --platform="linux/amd64" jrottenberg/ffmpeg:7.1-ubuntu2404 -i sample-5s_1.mp4 -vf "drawtext=text='Stack Overflow':fontcolor=white:fontsize=24:box=1:boxcolor=black@0.5:boxborderw=5:x=(w-text_w)/2:y=(h-text_h)/2" outfile/sample-5s_1_with_text.mp4`
```
</details>

## Previewing GitHub Pages locally

The project site is built from `README.md` using Jekyll. To preview it locally:

```sh
docker build -t docs -f docs/Dockerfile .
docker run --rm -p 4000:4000 docs
```

Then open http://localhost:4000.

# Reviewing


To make reviews simpler, try to limit changes to one functionnality or bug fix (no `and`)


# Merging the PR


Working on that project is not my day job, although I do enjoy maintaining it, I can't guarantee a review the same day.

Don't hesitate to ping me if an issue has been opened for too long.
